---
icon: lucide/database-zap
---

# Native Postgres driver

`dox_postgres_native` is the Postgres driver of the Dox ORM.

You use it through your models and queries. This page is for the connections, TLS, the types, the errors, and the driver with no ORM.

## Setup

`dox_orm` already depends on `dox_postgres_native`. Add it yourself only to use `PgNativePool` without the ORM:

```bash
dart pub add dox_postgres_native
```

The driver is Dart code. It has no library of its own, so the build downloads nothing for it. It runs on Linux, macOS and Windows.

### Options

Set the driver options in `extra` of the `ConnectionConfig`. See [All extra options](index.md#all-extra-options).

## Connections

All isolates that use the same settings share one pool. For the pool size, see [Pool settings](index.md#pool-settings).

### Request timeout

A request must not wait for a database that does not answer. `requestTimeout` is the longest time for one request, 300 seconds by default:

```dart
extra: <String, dynamic>{
  'requestTimeout': const Duration(seconds: 30),
},
```

The time includes the wait for a free connection, the start of a connection and the query. The start of a connection is the connect, TLS and the login. After this time, the request fails with a `PgException` that says `timeout`. The driver stops the query on the server and closes its connection. A transaction with no request for this time is rolled back.

### Connection age

After a failover, the host name of the database can point to a new address. `maxConnectionAge` closes each connection that is older than the limit:

```dart
extra: <String, dynamic>{
  'maxConnectionAge': const Duration(minutes: 30),
},
```

- The driver closes an old connection only when no query and no transaction uses it.
- The driver looks up the host name again for the next connection. Thus the pool goes to the new address.
- The driver also looks up the host name again after a connect that failed.
- If the lookup fails, the driver uses the last good addresses.

### Lost connections

A server can stop without a message, for example when its machine loses power. TCP keepalive finds such a connection, and it is always on:

- After 60 seconds with no data, the operating system sends a probe each 10 seconds.
- After 6 probes with no answer, the connection ends. The pool opens a new one when it is necessary.
- A Unix socket has no keepalive.

### Connections and isolates

The pool moves an idle connection to an isolate that waits for one. Two cases are special:

- An isolate that runs long synchronous code keeps its idle connections until it returns to its event loop. Other isolates can not get these connections during that time.
- When an isolate is killed during a query, the driver cancels the query on the server. Thus Postgres rolls back a write that was not complete.

## TLS

Use TLS when the database is on another machine. Set the mode with `extra['sslMode']`, `useSSL`, or `sslmode` in `DATABASE_URL`:

```dart
ConnectionConfig(
  driver: Driver.postgres,
  // ... host, user, password, database
  extra: <String, dynamic>{'sslMode': 'verify-full'},
  debug: false,
),
```

| Mode | What it does |
|---|---|
| disable | No TLS. The default. |
| prefer | TLS when the server has it. No certificate check. |
| require | TLS. No certificate check, like libpq. `useSSL: true` gives this mode. |
| verify-ca | TLS. The certificate is checked. With `sslRootCert`, the host name is not checked. Without `sslRootCert`, the host name is checked too, like verify-full. |
| verify-full | TLS. The certificate and the host name are checked. |

!!! warning
    Mode require does not check the server certificate. Use verify-full when your host supports it. Dox prints one warning per isolate for require.

### Trusting your own CA

verify-ca and verify-full trust the Mozilla roots and the roots of the system. For another CA, give a PEM file in `extra['sslRootCert']`:

```dart
extra: <String, dynamic>{
  'sslMode': 'verify-full',
  'sslRootCert': '/etc/ssl/certs/db-ca.pem',
},
```

In the url, use `sslrootcert`:

```bash
DATABASE_URL=postgres://app:secret@db.example.com/blog?sslmode=verify-full&sslrootcert=/etc/ssl/certs/db-ca.pem
```

Then only the certificates in that file are trusted. A missing or bad file throws a `PgException` when the pool opens. The driver does not read the `SSL_CERT_FILE` environment variable.

## Values and types

Rows come back with these Dart types. Send the same types as values. If Postgres can not pick the type of a value, add a cast, like `@id::int8`:

| Postgres | Dart |
|---|---|
| int2, int4, int8 | `int` |
| float4, float8 | `double` |
| numeric | `String` |
| text, varchar, char | `String` |
| bool | `bool` |
| timestamp, timestamptz, date | `DateTime` in UTC |
| infinity dates | the text 'infinity' or '-infinity' |
| time | `String`, like '13:45:01.5' |
| interval | `Duration` (a month is 30 days) |
| json, jsonb | the decoded JSON value |
| uuid | `String` |
| bytea | `Uint8List` |
| arrays of most types above | `List` |
| NULL | null |

Other types come back as a `Uint8List`. On insert and update, the ORM sends a `List` as JSON text. A raw query and the pool alone send it as an array. So use a raw query for a `text[]` column, and send `jsonEncode(list)` to the pool for a json column.

## Handling errors

A server error throws a `PgServerException`. Its `code` is the SQLSTATE, like 23505 for a unique violation:

```dart
try {
  await QueryBuilder.table('users')
      .insert(<String, dynamic>{'email': email});
} on PgServerException catch (error) {
  if (error.code == '23505') print('taken: ${error.constraint}');
}
```

It also has `severity` and `message`, and `detail`, `hint`, `schema`, `table`, `column` and `constraint` when the server sends them.

Other errors, like a down server, TLS or a timeout, throw a `PgException`. A cancelled query throws a `PgQueryCancelledException`, which is a `PgException`. All of them come from `package:dox_orm/dox_orm.dart`.

## Without Dox

### Opening a pool

`PgNativePool.open` opens a pool. `query` runs SQL and returns a `PgNativeResult` with `columns` and `rows`:

```dart
PgNativePool pool = PgNativePool.open(
  host: 'localhost',
  user: 'postgres',
  password: 'postgres',
  database: 'postgres',
);

PgNativeResult result = await pool.query(
  'SELECT id, name FROM users WHERE id = @id',
  parameters: <String, dynamic>{'id': 1},
);
print(result.rows); // [{id: 1, name: Ada}]
```

`parameters` is a map for `@name`, or a list for `$1, $2`. A host that starts with `/` is a Unix socket folder.

### Pool settings

`open` also takes `port` (5432), `maxConnections` (10), `timeZone`, `applicationName`, `sslMode`, `sslRootCert`, `requestTimeout`, `maxConnectionAge` and `idleTimeout`:

```dart
PgNativePool pool = PgNativePool.open(
  host: 'localhost',
  user: 'postgres',
  password: 'postgres',
  database: 'postgres',
  maxConnections: 20,
  requestTimeout: const Duration(seconds: 30),
  idleTimeout: const Duration(minutes: 5),
);
```

A request over `requestTimeout` fails with a timeout `PgException`. See [Request timeout](#request-timeout).

### Pool from a url

`PgNativePool.fromUrl` reads sslmode, sslrootcert and application_name from the url:

```dart
PgNativePool pool = PgNativePool.fromUrl(
    'postgres://user:pass@host:5432/db?sslmode=require');
```

### Transactions

`begin` gives a transaction id. Pass it as `transaction` to each query:

```dart
int tx = await pool.begin();
await pool.query('UPDATE users SET name = @n',
    parameters: <String, dynamic>{'n': 'Bob'}, transaction: tx);
await pool.commit(tx); // or pool.rollback(tx)
```

### Cancelling a query

Pass a `PgCancelToken` and call `cancel()`. `isCancelled` is true after it:

```dart
PgCancelToken token = PgCancelToken();
Future<PgNativeResult> slow =
    pool.query('SELECT pg_sleep(60)', cancelToken: token);
token.cancel();
try {
  await slow;
} on PgQueryCancelledException {
  print('stopped');
}
```

In a transaction, a cancelled query aborts the transaction, so roll it back. In the ORM, use [`cancelWith()`](query-builder.md#cancelling-a-query).

### Streaming rows

`stream` gives the rows in chunks of up to `chunkSize` rows, 1000 by default, so a large result does not fill the memory:

```dart
await for (PgNativeResult chunk in pool.stream(
  'SELECT * FROM events WHERE day = @day',
  parameters: <String, dynamic>{'day': '2026-01-01'},
  chunkSize: 500,
)) {
  for (Map<String, dynamic> row in chunk.rows) {
    // ...
  }
}
```

Stop the loop with `break` to stop the query. In the ORM, use [`cursor()`](query-builder.md#streaming-results).

### Sharing and closing a pool

Isolates that call `open` with the same settings get the same pool, so `maxConnections` is the limit for the process.

`pool.handle` is an `int` that works in every isolate of the process. Open the same pool there with `PgNativePool.fromHandle(handle)`. Call `close()` one time for each `open`, in the isolate that called `open`. The last `close()` disconnects the pool for all isolates. A pool from `fromHandle` can not close the shared pool:

```dart
PgNativePool other = PgNativePool.fromHandle(pool.handle);
pool.close();
```

### Building your program

The driver uses the sockets and the TLS library of the `dox_io` package, and `dox_io` has a build hook. Thus build a release with `dart build cli`:

```bash
dart build cli
```

The program is in `build/cli/<system>/bundle/bin/`, and the TLS library is in `build/cli/<system>/bundle/lib/`. Keep the two folders together. `dart compile exe` does not build a program that has a build hook.

## Next steps

- [Database](index.md): connections and settings.
- [Native MySQL driver](mysql-native.md): the MySQL driver.
- [Performance: database drivers](../digging-deeper/performance.md#database-drivers): driver speed.
