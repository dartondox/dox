---
icon: lucide/search-code
---

# Telescope

`dox_telescope` is a debug dashboard that records the requests, queries, exceptions, logs, jobs and more of your app, and shows them at `/telescope`.

Use it in development to see what one request did: its queries, its logs, its errors and how long each part took.

## Setup

Telescope keeps its entries in the database, so it needs the [ORM](../database/index.md). Add Telescope with one command:

```bash
dox add telescope
dox migrate
```

`dox add telescope` writes the config, the provider and a [migration](../database/migration.md) for the Telescope tables. It never overwrites a file. `dox migrate` makes the tables. They work on Postgres, MySQL and SQLite.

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

Telescope is on when `APP_ENV` is `development`, `local`, `test` or `testing`. In all other environments it is off, and adds nothing to the app. Set `enabled` to decide yourself, for example from a getter of your [env class](../digging-deeper/env.md):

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
| `enabled` | on in `development`, `local`, `test` and `testing` | Telescope records only when it is true. |
| `connection` | the default connection | The database connection of the tables. |
| `path` | `/telescope` | The path of the dashboard. |
| `watchers` | `defaultWatchers()` | [What Telescope records](#what-telescope-records). |
| `ignorePaths` | none | Paths that are not recorded. |
| `authorize`, `middleware` | none | [Who can open the dashboard](#who-can-open-the-dashboard). |
| `hiddenHeaders`, `hiddenFields`, `hiddenKeyPrefixes` | see [Hiding secrets](#hiding-secrets) | The values to hide. |
| `pruneHours` | `24` | [Removes older entries](#removing-old-entries). `0` keeps them. |
| `maxEntries` | `100000` | Keeps only this many entries. `0` keeps all. |
| `filter`, `filterBatch` | see [Details](#details) | Decide which entries are stored. |
| `tag` | none | Gives more tags to an entry. |
| `maxContentBytes` | `16384` | A longer text value is cut. |
| `maxEntryBytes` | `65536` | The maximum size of one entry. |
| `maxBufferBytes` | 16 MB | The maximum memory for entries that wait in each isolate. |
| `flushInterval` | 1 second | How long entries wait in memory before Telescope writes them. |

## Who can open the dashboard

In `development`, `local`, `test` and `testing`, everyone can open the dashboard. In all other environments the dashboard answers 403 until you set `authorize`.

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
| `RequestWatcher(slowMs:)` | `1000` | The time in milliseconds after which a request is slow. |
| `QueryWatcher(slowMs:)` | `100` | The time in milliseconds after which a query is slow. |
| `LogWatcher(level:)` | `debug` | The lowest log level that is recorded. |
| `ScheduleWatcher(recordSkipped:)` | `false` | Also records a run that a filter or a lock skipped. |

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

The menu has one list page for each type of entry. Click an entry to see its page. **Go live** refreshes a list every 5 seconds, and **Live** stops the refresh.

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

On an entry page, click a tag, a method, a status or a route to search for it. The **?** button next to the search box shows more examples.

### Reading the trace of a request

The page of a request, a job or a scheduled task shows a **trace**: one row for each thing that it did, in time order. Use it to find what made a request slow.

- The top shows the total time, and the time in queries, HTTP calls, Redis and the app.
- A query that ran more than one time is one row with a count, like `SELECT posts ×6`. This shows an N+1 problem.
- The chips above the trace show only some rows, for example queries, errors or slow rows.
- Click a row to see its details next to the trace.

### Pausing and clearing

**Pause recording** stops the recording in every isolate and process, and **Resume recording** starts it again. **Clear** removes all entries.

### Monitoring a tag

Telescope gives tags to entries, like `status:500`, `slow`, `failed` and `Auth:12` for the user id. Add a tag on the **Monitored tags** page to always store the entries with that tag.

### Changing the theme

The switch at the bottom of the menu sets the theme: **System**, **Light** or **Dark**.

## Hiding secrets

Telescope replaces secret values with `********` before it writes an entry. By default it hides:

| What | Default |
| --- | --- |
| Headers (`hiddenHeaders`) | `authorization`, `proxy-authorization`, `cookie`, `set-cookie`, `x-csrf-token`, `x-xsrf-token`, `x-api-key` |
| Fields (`hiddenFields`) | `password`, `password_confirmation`, `current_password`, `token`, `access_token`, `refresh_token`, `secret`, `client_secret`, `api_key`, `_token`, `csrf_token` |
| Cache and Redis keys (`hiddenKeyPrefixes`) | `session:`, `rate_limit:`, `auth:throttle:` |

A field is hidden at all depths of the input, the query string, the session, the answer, the cache values and the log data. The hidden columns of a model, and the passwords in a URL or a Redis command, are hidden too.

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

## Details

### Which entries are stored

In `development`, `local`, `test` and `testing`, Telescope stores every entry. In all other environments it stores only problems: exceptions, failed jobs, failed tasks, slow queries and requests with a 5xx status. Set `filter` to decide yourself:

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
