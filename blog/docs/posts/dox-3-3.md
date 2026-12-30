---
date:
  created: 2026-12-30
authors:
  - dox
categories:
  - Releases
tags:
  - release
slug: dox-3-3
description: Dox 3.3 has a new default HTTP server and a new HTTP client engine, both written in Dart. It also has faster JSON, tools for AI coding agents, and vector search.
---

# Dox 3.3 is out

In Dox 3.3, the default HTTP server, the HTTP client and the database drivers are written in Dart, not in Rust. JSON is faster, and there are new tools for AI coding agents.

![Dox 3.3: a Dart HTTP server and client, faster JSON, a live dox serve, tools for AI agents, and vector search](https://raw.githubusercontent.com/dartondox/assets/main/blogs/dox-3-3/cover.webp)

<!-- more -->

> **Key takeaways**
>
> - **A Dart server by default.** In our tests, it answered approximately 2 times as many requests as the native server when the handler waits.
> - **An HTTP client with no Rust.** The API is the same. In our tests, it did 3 to 11 times the requests of `package:http`.
> - **Postgres and MySQL drivers with no Rust.** The API is the same. In our tests, they did 6% to 10% more requests.
> - **Faster JSON.** In our tests, a server sent 7% to 10% more JSON answers a second than 3.2.
> - **`dox serve` with no restart.** A saved change goes live while the server runs.
> - **A typed API client** for Flutter, Dart and TypeScript, from your routes.
> - **AI tools.** `dox describe`, `dox audit`, `dox make:feature`, Telescope on the command line, and updated agent skills.
> - **Vector search in the ORM**, with pgvector on Postgres.
> - **New packages.** A queue dashboard (`dox_pulse`), a security check (`dox_audit`), a debug dashboard, notifications, and more. See [New packages](#new-packages).
> - **Two security fixes**, in `dox_auth` and `dox_telescope`. See [Security fixes](#security-fixes).
> - **One command to update:** `dox project:upgrade`. See [How to update](#how-to-update).

## The Dart server is the default

The default server is now `dox_http_server`, which is written in Dart. You do not change your code or your deployment. The largest gain is for handlers that wait, for example for a database:

![Requests a second, native server and Dart server. Async handler with 32,000 connections: 124,000 and 242,000. Static files over TLS: 84,000 and 114,000.](https://raw.githubusercontent.com/dartondox/assets/main/blogs/dox-3-3/server.webp)

Some tests are not faster: see [the full results](why-a-dart-http-server.md). Very small answers over HTTP/2 are 2% to 3% slower than in 3.2.

To go back to the native server, set `DOX_SERVER=native`. Some limits are different in the new server. See [Breaking changes](#breaking-changes).

Docs: [HTTP server](/latest/digging-deeper/http-server/), [Native server](/latest/digging-deeper/native-server/)

## The HTTP client has no Rust

`dox_http_client` 0.1.0 is written in Dart. The API stays the same, so your code does not change.

Requests a second, in a local test:

| Request | `package:http` | Dox | Change |
| --- | ---: | ---: | ---: |
| Small body, HTTPS, 512 connections | 21,600 | 232,900 | **11 times** |
| Small body, HTTP, 64 connections | 47,100 | 258,000 | **5.5 times** |
| 64 KB body, HTTPS, 64 connections | 3,600 | 12,500 | **3.5 times** |
| Small body, HTTPS, 1 connection | 4,300 | 12,100 | **2.8 times** |

Compared with version 0.0.10, small HTTP/1.1 requests are 27% to 29% faster, and small HTTP/2 requests are 45% faster.

## The database drivers have no Rust

`dox_postgres_native` and `dox_mysql_native` are now written in Dart. The package names and the API stay the same, so your code does not change.

Requests a second, in a local test with 10 connections:

| Database | 3.2 | 3.3 | Change |
| --- | ---: | ---: | ---: |
| Postgres, 1 core | 46,100 | 49,900 | **+8%** |
| Postgres, 2 cores | 68,700 | 74,400 | **+8%** |
| MySQL 8.4, 1 core | 42,700 | 46,800 | **+10%** |
| MySQL 8.4, 2 cores | 58,900 | 62,600 | **+6%** |

Docs: [Postgres driver](/latest/database/postgres-native/), [MySQL driver](/latest/database/mysql-native/)

## Faster JSON

- **A `@Dto` request body.** Approximately 2 times the requests, with 50 DTOs in the body.
- **A JSON answer.** Approximately 40% less time to write 50 DTOs.
- **`req.body` and `req.input()`.** Less than half the time, with 50 objects in the body.
- **Forms.** Approximately 2.5 times the requests, with a form of 1 KB.

For the full gain, run `build_runner` again.

Requests a second for JSON answers, on 2 cores with 512 connections:

| Test | 3.2 | 3.3 | Change |
| --- | ---: | ---: | ---: |
| JSON over HTTP/2 with no TLS | 397,000 | 438,000 | **+10%** |
| JSON over TLS | 212,000 | 226,000 | **+7%** |
| JSON with compression | 82,600 | 90,500 | **+10%** |

The two versions ran on the Dart server, so this is the gain of the new code only.

## A faster `dox serve`

On macOS and Linux, each saved change in `lib/` now goes live with no restart. If you refresh the page during a change, the request waits for the new code.

| Time from save to new code | 3.2 | 3.3 |
| --- | ---: | ---: |
| A route or a config file | 3.1 seconds | **0.4 seconds** |
| A model or a DTO, with `build_runner` | 2.8 seconds | **0.8 seconds** |
| Other code in `lib/app/` | 0.4 seconds | **0.3 seconds** |

Docs: [`dox serve`](/latest/reference/cli/#dox-serve)

## A typed API client

`dox client:generate` writes one file with a typed function for each route. The compiler then finds a wrong field in your front end.

```bash
dox client:generate ../app/lib/api.dart   # Flutter and Dart
dox client:generate ../web/src/api.ts     # TypeScript
```

Then call a route as a function:

```ts
const api = new Api('https://api.my.app');
const page = await api.posts.index({ page: 1 });
```

Docs: [API client](/latest/packages/api-client/)

## Tools for AI agents

These tools let an AI agent read the facts of your app and examine its own work.

![The loop of an AI agent. 1: dox describe, to learn the app. 2: dox make:feature, to build. 3: dox audit, to find security problems. 4: dox telescope:list, to find errors and slow parts. 5: dox replay, to send the same request again. Then it starts the next feature at step 2.](https://raw.githubusercontent.com/dartondox/assets/main/blogs/dox-3-3/agent.webp)

Docs: [AI agents](/latest/getting-started/ai-agents/)

### `dox describe`

Prints your app as JSON: routes, models, packages and migrations. The agent learns the app in one step.

```bash
dox describe
dox describe models
```

### `dox audit`

A new package that finds security problems before you deploy. It reads your code and does not use AI, so the same code always gives the same result.

```bash
dox add audit
dox build_runner:build
dox audit
```

It finds:

- A write route with no auth middleware.
- A secret field, such as a password, in the JSON of a model.
- A write route that reads input with no validation.
- SQL with a variable in its text (SQL injection).
- CORS that allows every origin.

It can also stop a CI job. A result with no problems does not prove that the app is safe.

Docs: [Audit](/latest/packages/audit/)

### `dox make:feature`

Writes a full feature from a short spec file: models, migrations, DTOs with validation, controllers, routes and tests.

```yaml title="specs/orders.yaml"
models:
  order:
    fields:
      reference: string|max:50|unique
      status: string|in:draft,paid|default:draft
      total: double|min:0
    routes: [index, show, store]
```

```bash
dox make:feature specs/orders.yaml --dry-run   # list the files
dox make:feature specs/orders.yaml
```

It never changes a file that you wrote.

Docs: [Generate a feature](/latest/digging-deeper/make-feature/)

### Telescope on the command line

An agent can now read the records of `dox_telescope`, the debug dashboard, so it sees what the app did.

```bash
dox telescope:list exceptions --limit=5   # the last errors
dox telescope:show <id>                   # one record, with its slowest part
dox replay <id>                           # send the request again
```

`dox replay` sends a real request, so a `POST` or `DELETE` changes the data again. These commands run only when `APP_ENV` is `development`, `local`, `test` or `testing`.

Docs: [Telescope](/latest/packages/telescope/#reading-entries-from-the-command-line)

### Updated agent skills

The skills in your project are copies, and they changed in 3.3. Get them again after you update:

```bash
dart run skills@ get --all
```

## Vector search in the ORM

Vector search finds rows by meaning. A search for "I can't log in" can find the article "Reset your password". It needs Postgres with the pgvector extension.

```dart
await schema.ensureVectorExtension();
await schema.create('articles', (Table table) {
  table.id();
  table.string('title');
  table.vector('embedding', 1536).nullable();
  table.vectorIndex('embedding');
});
```

A query puts the closest rows first:

```dart
List<Article> articles = await Article()
    .orderByVectorDistance('embedding', query)
    .limit(3)
    .get();
```

Dox does not make the embeddings. Your app gets them from an embedding API.

Docs: [Vector search](/latest/database/vector-search/)

## New packages

`dox_audit` comes out with 3.3. The others came out after 3.2. Add only the ones that you need.

| Package | What it does |
| --- | --- |
| [`dox_pulse`{ style="white-space: nowrap" }](/latest/packages/pulse/) | A dashboard and a supervisor for your queues, like Laravel Horizon |
| [`dox_audit`{ style="white-space: nowrap" }](/latest/packages/audit/) | Finds security problems in your app. See [`dox audit`](#dox-audit). |
| [`dox_telescope`{ style="white-space: nowrap" }](/latest/packages/telescope/) | A debug dashboard: requests, queries, errors, jobs and more |
| [`dox_notification`{ style="white-space: nowrap" }](/latest/packages/notification/) | Notifications by mail, SMS, Slack, Telegram, Discord, push, database and webhook |
| [`dox_otel`{ style="white-space: nowrap" }](/latest/packages/opentelemetry/) | OpenTelemetry traces, for example for Grafana or Datadog |
| [`dox_sentry`{ style="white-space: nowrap" }](/latest/packages/sentry/) | Errors, logs and traces in Sentry |
| [`dox_pdf_lib`{ style="white-space: nowrap" }](/latest/packages/pdf-lib/) | Makes and edits PDF files |

## Security fixes

- **`dox_auth`.** `revokeAllAccessTokens` could miss a token that `rotateAccessToken` made at the same moment. That token continued to work.
- **`dox_telescope`.** For a job with `ShouldBeEncrypted`, Telescope stored the job data as plain text. It now stores `encrypted`. To remove the old entries, run `dox telescope:clear`. This deletes all entries.

## How to update

Commit your work first, so that `git diff` shows each change. Then run:

```bash
dox update                       # get the new CLI first
dox project:upgrade --dry-run    # show the plan, change nothing
dox project:upgrade
dart run skills@ get --all       # get the updated agent skills
```

At the end, `dox project:upgrade` shows what to check by hand. It does not upgrade an app in a pub workspace.

### Update by hand

1. Update the `dox` CLI: `dox update`.
2. In your `pubspec.yaml`, set each Dox package to its new version from [Versions](#versions). Do not set all Dox packages to `^3.3.0`, because some packages have the version 0.1.0.
3. If the file has the line `dox_http_server: ^0.0.x`, remove the line or change it to `^0.1.0`.
4. Get the packages:

    ```bash
    dart pub upgrade
    ```

5. Make the [Breaking changes](#breaking-changes) that apply to your app.
6. Make the generated code again:

    ```bash
    dox build_runner:build
    ```

## Versions

| Package | New version |
| --- | --- |
| `dox_core` | 3.3.2 |
| `dox_annotation`, `dox_builder`, `dox_cache` | 3.3.0 |
| `dox_orm`, `dox_migration`, `dox_cache_database` | 3.3.0 |
| `dox_postgres_native`, `dox_mysql_native`, `ioredis` | 3.3.0 |
| `dox_auth`, `dox_validation`, `dox_queue`, `dox_queue_database` | 3.3.0 |
| `dox_openapi`, `dox_view`, `dox_mcp` | 3.3.0 |
| `dox_mailer`, `dox_storage`, `dox_inertia`, `dox_scheduler`, `dox_socketio` | 3.3.0 |
| `dox` (CLI) | 3.3.0 |
| `dox_http_server`, `dox_http_client` | 0.1.0 |
| `dox_grpc`, `dox_graphql`, `dox_graphql_builder`, `dox_graphql_orm` | 0.1.0 |
| `dox_telescope`, `dox_notification`, `dox_otel`, `dox_sentry`, `dox_pulse` | 0.1.0 |
| `dox_permission`, `dox_pdf_lib`, `dox_pdf_me` | 0.1.0 |
| `dox_audit`, `dox_convert`, `dox_io` (new) | 0.1.0 |

The other packages bring in `dox_convert` and `dox_io`. You do not add them by hand.

## Breaking changes

Most apps need no code change.

### Protections that are now on by default

The new default server has these limits for security:

- **Slow uploads.** After the first 10 seconds, a client that sends less than 240 bytes a second gets `408`. To stop the check, set `minBodyRate: 0`.
- **Clients that do not read.** The server closes the connection when a client does not read its answer for 30 seconds. To give a slow download more time, increase `idleTimeout`.

### Database connections

- **`requestTimeout` on Postgres.** It now includes the time to open a connection.
- **TEXT on MariaDB.** A TEXT column always gives a `String`, as on MySQL. Before, text such as `[]` became a list. If a model has a `Map` or `List` field on a TEXT column, add `@Column(cast: JsonCast())`.

### `dox serve` uses one isolate

This makes development faster, because Dox starts only one isolate after each change. To use more, set `totalIsolate` in `AppConfig`, or `APP_TOTAL_ISOLATE` in the starter app. Production does not change.

Full list: the CHANGELOG of each package.
