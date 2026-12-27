---
icon: lucide/search-code
---

# Telescope

`dox_telescope` is a debug dashboard that records the requests, queries, exceptions, logs, jobs and more of your app, and shows them at `/telescope`.

Use it in development to see what one request did: its queries, its logs, its errors and how long each part took.

## Setup

Telescope keeps its entries in the database, so it needs the [ORM](../database/index.md). The tables work on Postgres, MySQL and SQLite. Add Telescope and make its tables:

```bash
dox add telescope
dox migrate
```

### Setting up by hand

To set up Telescope without `dox add`, add the package and write the migration:

```bash
dart pub add dox_telescope
dox telescope:table
dox migrate
```

Put the settings in a config file. With no options, Telescope uses the defaults:

```dart title="lib/config/telescope.dart"
import 'package:dox_telescope/dox_telescope.dart';

TelescopeConfig telescopeConfig = TelescopeConfig();
```

Add a [provider](../digging-deeper/providers.md) that extends `TelescopeProvider`, and give it the config:

```dart title="lib/providers/telescope_provider.dart"
import 'package:dox_telescope/dox_telescope.dart';
import 'package:my_app/config/telescope.dart';

class AppTelescopeProvider extends TelescopeProvider {
  AppTelescopeProvider() : super(telescopeConfig);
}
```

Run `dart run build_runner build` to add the provider to `lib/generated/container.g.dart`.

### Opening the dashboard

Start the app. The server log shows the address of the dashboard:

```text
Telescope: http://127.0.0.1:3000/telescope
```

## Configuration

### Turning Telescope on and off

Telescope is on when `APP_ENV` is development, local, test or testing. This page names these four the development environments. In all other environments Telescope is off, and adds nothing to the app. Set `enabled` to decide yourself, for example from a getter of your [env class](../digging-deeper/env.md):

```dart
TelescopeConfig(enabled: env.telescopeEnabled)
```

### Using another database connection

The tables are on the default connection. Set `connection` to keep the entries away from the data of the app. Run the migration on that connection too:

```dart
TelescopeConfig(connection: 'telescope')
```

### Changing the path

Set `path` to move the dashboard:

```dart
TelescopeConfig(path: '/debug')
```

### Ignoring paths

Requests to the paths of `ignorePaths`, and to the paths under them, are not recorded. Use it for a health check or other noise:

```dart
TelescopeConfig(ignorePaths: <String>['/health'])
```

### All options

| Option | Default | Meaning |
| --- | --- | --- |
| `enabled` | on in a development environment | Telescope records only when it is true. |
| `connection` | the default connection | The database connection of the tables. |
| `path` | `/telescope` | The path of the dashboard. |
| `watchers` | `defaultWatchers()` | [What Telescope records](#what-telescope-records). |
| `ignorePaths` | none | Paths that are not recorded. |
| `authorize`, `middleware` | none | [Who can open the dashboard](#who-can-open-the-dashboard). |
| `hiddenHeaders`, `hiddenFields`, `hiddenKeyPrefixes` | see [Hiding secrets](#hiding-secrets) | The values to hide. |
| `pruneHours` | 24 | [Removes older entries](#removing-old-entries). 0 keeps them. |
| `maxEntries` | 100000 | Keeps only this many entries. 0 keeps all. |
| `filter`, `filterBatch` | see [Choosing what is stored](#details) | Decide which entries are stored. |
| `tag` | none | Gives more tags to an entry. |
| `maxContentBytes` | 16384 | A longer text value is cut. |
| `maxEntryBytes` | 65536 | The maximum size of one entry. |
| `maxBufferBytes` | 16 MB | The maximum memory for entries that wait in each isolate. |
| `flushInterval` | 1 second | How long entries wait in memory before Telescope writes them. |

## Who can open the dashboard

In a development environment, everyone can open the dashboard. In all other environments the dashboard answers 403 until you set `authorize`.

!!! warning
    The dashboard shows request data, SQL, emails and session data. Before you turn on Telescope outside your own machine, set `authorize` and let only trusted users in.

`authorize` gets the request and says if the dashboard opens. `middleware` runs before it. Use [`AuthMiddleware`](../security/authentication.md) there, so that `authorize` can read `req.auth`:

```dart
TelescopeConfig(
  enabled: true,
  middleware: <Object>[AuthMiddleware()],
  authorize: (DoxRequest req) => req.auth?.id() == 1,
)
```

## What Telescope records

Each **watcher** records one type of entry, and each type has its own page on the dashboard. `defaultWatchers()` gives all of them:

| Watcher | Records |
| --- | --- |
| `RequestWatcher` | Each request, with its input, headers, session and answer. |
| `QueryWatcher` | Each SQL query, with its values and its time. |
| `ExceptionWatcher` | Each reported error, with its stack trace. |
| `LogWatcher` | Each log line. |
| `DumpWatcher` | The values that you give to `Telescope.dump`. |
| `EventWatcher` | Your own entries, from `Telescope.record`. |
| `JobWatcher` | Each job of the [queue](../digging-deeper/queue.md). |
| `BatchWatcher` | Each job batch of the queue. |
| `ScheduleWatcher` | Each run of a [scheduled task](../digging-deeper/scheduler.md). |
| `CacheWatcher` | Each [cache](../digging-deeper/cache.md) call. |
| `GateWatcher` | Each [gate](../security/authorization.md) check. |
| `HttpClientWatcher` | Each outgoing HTTP request. |
| `MailWatcher` | Each sent [email](../digging-deeper/mail.md). |
| `NotificationWatcher` | Each sent [notification](../digging-deeper/notifications.md). |
| `ModelWatcher` | Each create, update and delete of a model. |
| `RedisWatcher` | Each Redis command. |
| `ViewWatcher` | Each view render. |
| `InertiaWatcher` | Each Inertia page. |

Requests that match no route are not recorded.

### Choosing the watchers

Give your own list to `watchers`. Telescope records only the types in the list:

```dart
TelescopeConfig(
  watchers: <Watcher>[
    RequestWatcher(),
    QueryWatcher(),
    ExceptionWatcher(),
    LogWatcher(),
  ],
)
```

### Setting the options of a watcher

Some watchers have options. A request or a query that takes longer than `slowMs` gets the mark `slow`:

```dart
TelescopeConfig(
  watchers: <Watcher>[
    RequestWatcher(slowMs: 500),
    QueryWatcher(slowMs: 50),
    LogWatcher(level: 'warn'),
    ScheduleWatcher(recordSkipped: true),
  ],
)
```

| Option | Default | Meaning |
| --- | --- | --- |
| `RequestWatcher(slowMs:)` | 1000 | The time in milliseconds after which a request is slow. |
| `QueryWatcher(slowMs:)` | 100 | The time in milliseconds after which a query is slow. |
| `LogWatcher(level:)` | `debug` | The lowest log level that is recorded. |
| `ScheduleWatcher(recordSkipped:)` | false | Also records a run that a filter or a lock skipped. |

### Dumping a value

`Telescope.dump` shows a value on the Dumps page, together with the request that made it. When Telescope is off, it does nothing:

```dart
Telescope.dump(order.toJson());
```

### Recording your own entries

To record something of your own, extend `TelescopeEntry` and give it to `Telescope.record`. The entry shows on the Events page:

```dart
class PaymentEntry extends TelescopeEntry {
  PaymentEntry(this.orderId, this.cents);

  final int orderId;
  final int cents;

  @override
  EntryType get type => EntryType.event;

  @override
  List<String> get tags => <String>['order:$orderId'];

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'summary': 'payment $orderId',
    'cents': cents,
  };
}

Telescope.record(PaymentEntry(order.id, 1200));
```

## Using the dashboard

The menu has one list page for each type of entry. Click an entry to see its page. "Go live" refreshes a list every 5 seconds, and "Live" stops the refresh.

### Searching

The search box finds entries on the list page that you are on. Put spaces or commas between the terms. An entry must match all of them:

```text
method:get path:/users status:500
```

| Term | Finds |
| --- | --- |
| `boom` | The word in a value of the entry or of its tags. Case is ignored. |
| `"two words"` | The words together, as one term. |
| `status:500` | The field or the tag `status` with this value. |
| `status:5*` | A value that starts with `5`. |
| `headers.accept:json` | A field inside a field. |
| `-status:200` | The entries that do not match the term. |

On an entry page, click a tag, a method, a status or a route to search for it. The "?" button next to the search box shows more examples.

### Reading the trace of a request

The page of a request, a job or a scheduled task shows a **trace**: one row for each thing that it did, in time order. Use it to find what made a request slow.

- The top shows the total time, and the time in queries, HTTP calls, Redis and the app.
- A query that ran more than one time is one row with a count, like `SELECT posts ×6`. This shows an N+1 problem.
- The chips above the trace show only some rows, for example queries, errors or slow rows.
- Click a row to see its details next to the trace.

### Pausing and clearing

"Pause recording" stops the recording in every isolate and process, and "Resume recording" starts it again. "Clear" removes all entries.

To do the same from the command line:

```bash
dox telescope:pause
dox telescope:resume
dox telescope:clear
```

### Monitoring a tag

Telescope gives tags to entries, like `status:500`, `slow`, `failed` and `Auth:12` for the user id. Add a tag on the "Monitored tags" page to always store the entries with that tag.

To add or remove a tag from the command line:

```bash
dox telescope:monitor Auth:12
dox telescope:unmonitor Auth:12
```

With no tag, `dox telescope:monitor` prints the monitored tags as JSON:

```json
{"tags":["Auth:12","slow"]}
```

## Reading entries from the command line

`dox telescope:list` and `dox telescope:show` print the entries as JSON, so a coding agent or a script can read what the app recorded. The app does not have to run, but the database must run. These two commands only read, and they use the same database as the [commands that remove entries](#removing-entries-with-a-command).

!!! warning
    These commands print SQL values, log messages and exception messages. Telescope does not hide them, and an agent can send them to its AI provider. Use them only on a database with no data of real users.

The two commands and [`dox replay`](#sending-a-recorded-request-again) run only in a development environment. The other Telescope commands run in all environments.

### Listing entries

With no type, `dox telescope:list` prints the number of entries of each type, and if the recording is paused:

```bash
dox telescope:list
```

```json
{"paused":false,"types":{"requests":42,"queries":310,"exceptions":2}}
```

Give a type to get its newest entries. The type is the name in the address of its list page, for example `requests`, `queries` or `client-requests`:

```bash
dox telescope:list exceptions --limit=5
```

The newest entry is first. Each entry has an `id`:

```json
{
  "total": 1,
  "page": 1,
  "entries": [
    {
      "id": "6c8a...",
      "type": "exceptions",
      "label": "error StateError",
      "detail": "boom",
      "error": true,
      "time": "2026-01-05T10:35:26.796Z"
    }
  ]
}
```

`--limit` is 20 by default, and at most 200. `--page` gives the next entries, and `total` is the number of all entries that match. A new entry shows after `flushInterval`.

### Searching the entries

`--search` takes the same terms as the [search box](#searching) of the dashboard. Put the terms in quotes:

```bash
dox telescope:list requests --search="status:5*"
dox telescope:list requests --search="path:/posts slow"
dox telescope:list jobs --search="status:failed"
```

### Reading an entry and its trace

Give the `id` of an entry to `dox telescope:show`:

```bash
dox telescope:show 6c8a...
```

The output has two keys. `entry` is the entry with its tags and its full `content`. `trace` is all that ran in the same request, job or scheduled task. An entry that is alone has no `trace`. This example is shortened:

```json
{
  "root": {"id": "9f2c...", "type": "requests", "label": "GET /posts",
    "duration_ms": 48.2},
  "total_ms": 48.2,
  "time_ms": {"query": 31.5, "http": 0.0, "redis": 0.0, "app": 16.7},
  "queries": 7,
  "errors": 1,
  "slowest": {"id": "41d0...", "type": "queries",
    "label": "SELECT comments", "duration_ms": 9.8},
  "spans": [
    {"id": "b7e1...", "type": "queries", "label": "SELECT posts",
      "duration_ms": 1.4, "start_ms": 2.1},
    {"id": "41d0...", "type": "queries", "label": "SELECT comments",
      "duration_ms": 30.1, "start_ms": 4.2, "count": 6},
    {"id": "6c8a...", "type": "exceptions", "label": "error StateError",
      "detail": "boom", "error": true, "start_ms": 40.3}
  ]
}
```

| Key | Value |
| --- | --- |
| `root` | The request, the job or the scheduled task. |
| `total_ms` | The total time. |
| `time_ms` | The time in queries, HTTP calls, Redis and the app. |
| `queries`, `errors` | The number of queries and of errors. |
| `slowest` | The span with the longest time. |
| `spans` | One span for each thing that ran, in the order of the start time. |
| `count` | The query ran this number of times. `duration_ms` is then the total time of the runs, and `id` is the first run with an error. If there is no error, it is the first slow run, else the first run. |
| `spans_left_out` | The trace shows the first 200 spans, and all errors and slow spans. This is the number of the other spans. |

To see the full data of a span, give its `id` to `dox telescope:show`.

`--only` shows only some spans: `queries`, `http`, `redis`, `cache`, `logs`, `errors` or `slow`. The totals stay those of the full trace:

```bash
dox telescope:show 6c8a... --only=errors
```

### Using the commands with a coding agent

The package has the skill `dox-telescope-debug`. It shows a coding agent how to find the cause of a problem with these commands. It also shows how to use [`dox replay`](#sending-a-recorded-request-again). [Install the skills](../getting-started/ai-agents.md) in the root folder of your app:

```bash
dart run skills@ get
```

Then ask the agent about the problem, for example "Why does GET /posts give a 500?".

## Sending a recorded request again

After you correct a bug, send the request that showed the bug again to see the result. `dox replay` makes that request from its record, so you do not make it by hand. It prints the recorded status and the new status, so you can see if the correction works.

!!! warning
    A replay is a real request. A POST, PUT, PATCH or DELETE changes the data again. It can also send an email again or take a payment again.

The command runs only in a development environment. When it fails, the message goes to stderr and the exit code is 1. An answer with an error status, for example 500, is not a failure of the command: the exit code is 0. In a script, read `replay.status`.

### Replaying a request

Give the `id` of an entry of the type `requests` to `dox replay`. The name of the command is `replay`, not `telescope:replay`. The app must run, and the database must run:

```bash
dox telescope:list requests --search="status:5*"
dox replay a3d7...
```

```json
{
  "request": {
    "method": "POST",
    "base": "http://localhost:3000",
    "uri": "/posts"
  },
  "recorded": {"status": 500, "duration_ms": 41.2},
  "replay": {"status": 201, "duration_ms": 12.8, "body": {"id": 7}},
  "same_status": false
}
```

| Key | Value |
| --- | --- |
| `request` | The method, the address (`base`) and the recorded `uri`. |
| `recorded` | The status and the time of the recorded request. |
| `replay` | The status, the time and the body of the new answer. The body is JSON, or text when the answer is not JSON. |
| `same_status` | True when the two statuses are the same. |

The command does not follow a redirect. `replay` then has the `location` of the redirect.

Telescope records the replay as a new request. Wait 2 seconds (more if you set a longer `flushInterval`), then find it:

```bash
dox telescope:list requests --limit=1
```

### Changing the address

The command sends the request to `http://localhost`, on the port of `APP_PORT`. If `APP_PORT` is not set, it uses `PORT`. If `PORT` is not set, it uses 3000. It never sends the request to the recorded host.

`--base` gives another address. The command then does not send the recorded `Host` header:

```bash
dox replay a3d7... --base=http://localhost:8080
```

Do not give the address of a server that has the data of real users.

### Giving the hidden values

Telescope does not store the [hidden values](#hiding-secrets), for example a password or the `authorization` header. When the request has hidden values, the command prints their names and stops. It sends nothing:

```text
Telescope hides some values of this request. Give them:
  --header="authorization: <value>"
  --set="user.password=<value>"
or send the request without them: --without-hidden
```

`--header` gives a header. `--set` gives a hidden field of the query or the body:

```bash
dox replay a3d7... \
  --header="authorization: Bearer <token>" \
  --set="user.password=<password>"
```

The name of a field is its path, with dots: `user.password` for the query key `user[password]`, or for the JSON field `password` in `user`. An item of a list has its index in the path: `items.0.token`. The query and the body can have the same hidden field. Then `token` is the field of the body, and `query.token` is the field of the query.

When only a part of a URL in a field is hidden, give the full URL of that field: `--set="callback_url=https://x.com/cb?token=<token>"`. When the hidden JSON value was not a text, give a JSON value: `--set="token=1234"` then sends a number. `--set` gives only hidden values. The command stops when the request has no hidden value with that path. `--header` can also replace a header that is not hidden, or add a header.

A value on the command line can stay in the history of your shell. The command does not print the values that you give, but the answer of the app can have them.

### Leaving out the hidden values

`--without-hidden` sends the request without the hidden headers and fields that you did not give. Use it when the request does not need them:

```bash
dox replay a3d7... --without-hidden
```

### Setting the timeout

The command waits 30 seconds for the full answer. `--timeout` changes the number of seconds:

```bash
dox replay a3d7... --timeout=120
```

After a timeout, the app can still complete the request. Before you replay a POST, PUT, PATCH or DELETE again, look at the data.

### Reading the entry from another database

The command reads the entry from the same database as the [commands that remove entries](#removing-entries-with-a-command). `--url` gives another database:

```bash
dox replay a3d7... --url=postgres://user:pass@host:5432/telescope
```

### Requests that can not be replayed

The record is not always the full request. The command refuses these requests, because a different request gives a result that is not correct:

- a request with files (`multipart/form-data`). Telescope does not record files.
- a request with a body that is not a JSON object or a form, for example a JSON list or plain text
- a request with a value that Telescope cut because it was too long, and an entry that was too large to record in full
- a form that has the same field more than one time without brackets, for example `tags=a&tags=b`
- a request with a user name, a password or a `#` part in a URL, when Telescope removed that part. This applies to a body field (for example `url`) and to a header (for example `Referer`). If the same URL also has a hidden query field, the command asks for the full URL.

For a URL in the query, the command can ask for the full value or send the recorded value.

The command also refuses some rare requests, for example a text with a NUL character. The message gives the reason.

## Reading entries from the command line

Two commands print the entries as JSON, so a coding agent or a script can read what the app recorded. The app does not have to run, but the database must run. The commands only read, and they use the same database as the [commands that remove entries](#removing-entries-with-a-command).

!!! warning
    Telescope does not hide the values of SQL queries, the messages of log lines and the messages of exceptions. An agent can send them to its AI provider. Use the commands only on a database that has no data of real users. The commands run only when `APP_ENV` is `development`, `local`, `test` or `testing`.

### Listing entries

With no type, `dox telescope:list` prints the number of entries of each type:

```bash
dox telescope:list
```

```json
{"types":{"requests":42,"queries":310,"exceptions":2}}
```

Give a type to get its newest entries. The type is the name in the address of its list page, for example `requests`, `queries` or `client-requests`:

```bash
dox telescope:list exceptions --limit=5
```

The newest entry is first. Each entry has an `id`:

```json
{
  "total": 1,
  "page": 1,
  "entries": [
    {
      "id": "6c8a...",
      "type": "exceptions",
      "label": "error StateError",
      "detail": "boom",
      "error": true,
      "time": "2026-01-05T10:35:26.796Z"
    }
  ]
}
```

`--limit` is 20 by default, and at most 200. `--page` gives the next entries, and `total` is the number of all entries that match. A new entry shows after `flushInterval`.

### Searching the entries

`--search` takes the same terms as the [search box](#searching) of the dashboard. Put the terms in quotes:

```bash
dox telescope:list requests --search="status:5*"
dox telescope:list requests --search="path:/posts slow"
dox telescope:list jobs --search="status:failed"
```

### Reading an entry and its trace

Give the `id` of an entry to `dox telescope:show`:

```bash
dox telescope:show 6c8a...
```

The output has two keys. `entry` is the entry with its tags and its full `content`. `trace` is all that ran in the same request, job or scheduled task. An entry that is alone has no `trace`. This example is shortened:

```json
{
  "root": {"id": "9f2c...", "type": "requests", "label": "GET /posts",
    "duration_ms": 48.2},
  "total_ms": 48.2,
  "time_ms": {"query": 31.5, "http": 0.0, "redis": 0.0, "app": 16.7},
  "queries": 7,
  "errors": 1,
  "slowest": {"id": "41d0...", "type": "queries",
    "label": "SELECT comments", "duration_ms": 9.8},
  "spans": [
    {"id": "b7e1...", "type": "queries", "label": "SELECT posts",
      "duration_ms": 1.4, "start_ms": 2.1},
    {"id": "41d0...", "type": "queries", "label": "SELECT comments",
      "duration_ms": 30.1, "start_ms": 4.2, "count": 6},
    {"id": "6c8a...", "type": "exceptions", "label": "error StateError",
      "detail": "boom", "error": true, "start_ms": 40.3}
  ]
}
```

| Key | Value |
| --- | --- |
| `root` | The request, the job or the scheduled task. |
| `total_ms` | The total time. |
| `time_ms` | The time in queries, HTTP calls, Redis and the app. |
| `queries`, `errors` | The number of queries and of errors. |
| `slowest` | The span with the longest time. |
| `spans` | One span for each thing that ran, in the order of the start time. |
| `count` | The query ran this number of times. `duration_ms` is then the total time of the runs, and `id` is the first slow run, if there is one. |
| `spans_left_out` | The trace shows the first 200 spans, and all errors and slow spans. This is the number of the other spans. |

To see the full data of a span, give its `id` to `dox telescope:show`.

### Using the commands with a coding agent

The package has the skill `dox-telescope-debug`, which shows a coding agent how to find the cause of a problem with these commands. [Install the skills](../getting-started/ai-agents.md) in the root folder of your app:

```bash
dart run skills@ get
```

Then ask the agent about the problem, for example "Why does GET /posts give a 500?".

## Hiding secrets

Telescope replaces secret values with `********` before it writes an entry. By default it hides:

| What | Default |
| --- | --- |
| Headers (`hiddenHeaders`) | `authorization`, `proxy-authorization`, `cookie`, `set-cookie`, `x-csrf-token`, `x-xsrf-token`, `x-api-key` |
| Fields (`hiddenFields`) | `password`, `password_confirmation`, `current_password`, `token`, `access_token`, `refresh_token`, `secret`, `client_secret`, `api_key`, `_token`, `csrf_token` |
| Cache and Redis keys (`hiddenKeyPrefixes`) | `session:`, `rate_limit:`, `auth:throttle:` |

A field is hidden at all depths of the input, the query string, the session, the answer, the cache values and the log data. The hidden columns of a model and the passwords in a Redis command are hidden too.

In a URL, Telescope hides the user name, the password, the `#` part and the hidden fields of the query. It does this in these places:

- the address of a request and of an outgoing HTTP request
- the headers `Referer`, `Location`, `Content-Location` and `Refresh`
- the fields with these names: `url`, `uri`, `href`, `link`, `redirect`, `redirect_url`, `redirect_uri`, `return_url`, `callback_url`, `location` and `referer`

In a field with a different name, for example `webhook_url`, a URL is stored in full. Add that name to `hiddenFields`.

The recorded address of a request can still show the secrets of a URL that is a query value, for example `?url=https%3A%2F%2F...`. To hide the full value, add the name of the field to `hiddenFields`. Do not add `uri`: this also hides the address of all recorded requests, and `dox replay` can not send them. `url` also hides the `url` field of outgoing HTTP requests. Their `summary` still shows the address.

### Adding your own keys

Give your own list to hide more. The list replaces the default, so keep the default in it. The case of the names is ignored:

```dart
TelescopeConfig(
  hiddenHeaders: <String>[
    ...TelescopeConfig.defaultHiddenHeaders,
    'x-tenant-key',
  ],
  hiddenFields: <String>[
    ...TelescopeConfig.defaultHiddenFields,
    'card_number',
  ],
)
```

!!! warning
    Telescope does not hide the values of SQL queries, the messages of log lines, or the messages and stack traces of exceptions. Do not put secrets in them, or remove the watcher.

## Removing old entries

While the app runs, Telescope removes old entries itself every few minutes. It removes the entries older than `pruneHours`, and keeps at most `maxEntries`:

```dart
TelescopeConfig(pruneHours: 48, maxEntries: 20000)
```

### Removing entries with a command

`dox telescope:prune` removes the entries older than 24 hours, or older than `--hours`. `dox telescope:clear` removes all entries:

```bash
dox telescope:prune --hours=48
dox telescope:clear
```

The commands use the database of the migrations. When the tables are on another connection, set the env key `TELESCOPE_DATABASE_URL`, or give `--url`:

```bash
dox telescope:prune --url=postgres://user:pass@host:5432/telescope
```

## Choosing what is stored {#details}

In a development environment, Telescope stores every entry. In all other environments it stores only problems: exceptions, failed jobs, failed tasks, slow queries and requests with a 5xx status. Set `filter` to decide yourself:

```dart
TelescopeConfig(
  filter: (IncomingEntry e) =>
      e.isProblem || e.type == EntryType.job,
)
```

`TelescopeConfig.onlyProblems` is the filter for problems only.

### Storing only some requests

`filterBatch` gets all entries of one request, job or task when it ends, and says if they are stored. This example keeps only the requests with an exception:

```dart
TelescopeConfig(
  filterBatch: (List<IncomingEntry> batch) => batch.any(
    (IncomingEntry e) => e.type == EntryType.exception,
  ),
)
```

### Adding tags

`tag` gives more tags to an entry, so that you can search for them:

```dart
TelescopeConfig(
  tag: (IncomingEntry e) => <String>['tenant:${tenantOf(e)}'],
)
```

`filter`, `filterBatch` and `tag` get the entry before Telescope hides the secrets. Do not log or send the content of an entry from them.

## Next steps

- [Providers](../digging-deeper/providers.md): how the app starts a package.
- [Migration](../database/migration.md): run the migration of the tables.
- [Authentication](../security/authentication.md): log the user in before `authorize`.
