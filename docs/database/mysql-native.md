---
icon: lucide/database-zap
---

# Native MySQL driver

`dox_mysql_native` is the MySQL and MariaDB driver of the Dox ORM.

You use it through your models and queries. This page is for the types, the errors, and the driver with no ORM. The driver works with MySQL 8.4 and MariaDB 11. It also works with older servers and with proxies that end a result with EOF packets.

## Setup

`dox_orm` already depends on `dox_mysql_native`. Add it yourself only to use `MysqlNativePool` without the ORM:

```bash
dart pub add dox_mysql_native
```

The driver is Dart code. It has no library of its own, so the build downloads nothing for it. It runs on Linux, macOS and Windows.

### Options

Set the driver options in `extra` of the `ConnectionConfig`. See [All extra options](index.md#all-extra-options).

The connection uses utf8mb4. A login with sha256_password does not work. The default caching_sha2_password and mysql_native_password work. Without TLS, a caching_sha2_password login encrypts the password with the TLS library of `dox_io`.

### Behind a proxy

Behind a proxy like ProxySQL, turn off `serverKill`. There, the `KILL QUERY` of a cancelled query can reach another server:

```dart
extra: <String, dynamic>{'serverKill': false},
```

A cancelled query then fails in Dart at once, but it runs to its end on the server. In `DATABASE_URL`, use `?serverKill=false`.

### Stopping a query on the server

A cancelled or timed out query must not continue on the server. With `serverKill` on, the driver opens a new connection and sends `KILL QUERY` or `KILL` for the query:

- The new connection goes only to the address of the connection of the query. If it reaches a different server, the driver sends no KILL and prints a warning.
- A pool has at most 4 of these connections at one time. More cancels wait.
- Each of these connections counts for `max_user_connections`.
- If the driver can not tell that the KILL stopped the query, it closes the connection of the query.

### Request timeout

`requestTimeout` is the longest time for one request: the wait for a free connection, the connect and the query. After this time, the request fails with a `MysqlException`, and the driver closes its connection. The commands that the driver sends itself, like a rollback or a session reset, have the same limit.

### Connections and isolates

All isolates that use the same settings share one pool. The pool moves an idle connection, with its session, to an isolate that waits for one. For the pool size, see [Pool settings](index.md#pool-settings).

## Types

Rows come back with these Dart types:

| MySQL, MariaDB | Dart |
|---|---|
| TINYINT(1) (`boolean()`) | `bool` |
| TINYINT, SMALLINT, INT, BIGINT, YEAR | `int` |
| FLOAT, DOUBLE, DECIMAL | `double` |
| CHAR, VARCHAR, TEXT, ENUM | `String` |
| DATE, DATETIME, TIMESTAMP | `DateTime` in UTC |
| TIME | `String`, like 12:34:56 |
| JSON | the decoded JSON value |
| BLOB, BINARY, VARBINARY | `Uint8List` |
| NULL | null |

MariaDB keeps JSON columns as LONGTEXT. So on MariaDB, TEXT that holds a JSON object or array comes back decoded.

## Handling errors

Every error throws a `MysqlException`. For a server error, `code` is the MySQL error number, like 1062 for a duplicate key:

```dart
try {
  await QueryBuilder.table('users')
      .insert(<String, dynamic>{'email': email});
} on MysqlException catch (error) {
  if (error.code == 1062) print('taken');
}
```

`sqlState` is the 5 letter SQLSTATE. For other errors, like a down server, both are null. A cancelled query throws a `MysqlQueryCancelledException`. They come from `package:dox_orm/dox_orm.dart`.

## Without Dox

### Opening a pool

`MysqlNativePool.open` opens a pool. `query` returns a `MysqlNativeResult` with `columns` and `rows`:

```dart
MysqlNativePool pool = MysqlNativePool.open(
  host: 'localhost',
  user: 'root',
  password: 'password',
  database: 'app',
);

MysqlNativeResult result = await pool.query(
  'SELECT id, name FROM users WHERE id = ?',
  parameters: <Object?>[1],
);
print(result.rows); // [{id: 1, name: Ada}]
```

`parameters` is a list for `?`, or a map for `@name`. A write also gives the new id and the changed row count:

```dart
MysqlNativeResult insert = await pool.query(
  'INSERT INTO users (name) VALUES (@name)',
  parameters: <String, dynamic>{'name': 'Bob'},
);
print(insert.insertId);     // the new AUTO_INCREMENT id
print(insert.affectedRows); // 1
```

### Pool settings

`open` also takes `port` (3306), `maxConnections` (10), `secure` (TLS), `verifyCertificate`, `sslRootCert`, `statementCacheSize` (32), `requestTimeout`, `maxConnectionAge`, `idleTimeout` and `serverKill`:

```dart
MysqlNativePool pool = MysqlNativePool.open(
  host: 'localhost',
  user: 'root',
  password: 'password',
  database: 'app',
  secure: true,
  sslRootCert: '/etc/ssl/certs/db-ca.pem',
  requestTimeout: const Duration(seconds: 30),
);
```

A host that starts with `/` is a Unix socket file. Here `maxConnectionAge` has no limit by default, and `idleTimeout` is 12 hours.

With `secure`, the Mozilla roots stay trusted, and `sslRootCert` adds the certificates of a PEM file. A file that is missing or not valid throws an `ArgumentError` when the pool opens. Without `secure`, the driver ignores `sslRootCert` and prints a warning.

### Pool from a url

`MysqlNativePool.fromUrl` reads the settings from the options of the url, like `?pool_max=20`:

```dart
MysqlNativePool pool =
    MysqlNativePool.fromUrl('mysql://root:password@localhost:3306/app');
```

| Option | Default | What it does |
|---|---|---|
| `pool_max` | 100 | Most connections in the pool. |
| `pool_min` | 10 | Idle connections above this number close after `inactive_connection_ttl` seconds. |
| `stmt_cache_size` | 32 | Prepared statements kept per connection. |
| `request_timeout_ms` | 300000 | `requestTimeout`, in milliseconds. |
| `conn_ttl` | none | `idleTimeout`, in seconds. |
| `abs_conn_ttl` | none | `maxConnectionAge`, in seconds. |
| `server_kill` | true | `serverKill`. |
| `reset_connection` | true | Reset the session when a connection has no query left. If the server refuses the reset, the driver closes the connection. `open` sets it to false, so the prepared statements stay. |
| `tcp_keepalive` | off | Milliseconds with no data before a TCP keepalive probe. The driver rounds the value up to full seconds. |
| `require_ssl` | false | `secure`. |
| `verify_ca`, `verify_identity` | true | false skips the check of the certificate or of the host name. |
| `ssl_ca` | none | `sslRootCert`. |
| `socket` | none | The path of a Unix socket file. |

An option that the driver does not know throws an `ArgumentError`. The full list is in the [README](https://pub.dev/packages/dox_mysql_native) of the package.

### Transactions

`begin` gives a transaction id. `execute` is like `query`, but it sends no rows back:

```dart
int tx = await pool.begin();
await pool.execute('UPDATE users SET name = ?',
    parameters: <Object?>['Cy'], transaction: tx);
await pool.commit(tx); // or pool.rollback(tx)
```

### Cancelling a query

Pass a `MysqlCancelToken` to `query`, `execute` or `stream`, and call `cancel()`. `isCancelled` is true after it:

```dart
MysqlCancelToken token = MysqlCancelToken();
Future<MysqlNativeResult> slow =
    pool.query('SELECT SLEEP(10)', cancelToken: token);
token.cancel(); // slow fails with MysqlQueryCancelledException
```

In the ORM, use [`cancelWith()`](query-builder.md#cancelling-a-query).

### Streaming rows

`stream` gives the rows in chunks of up to `chunkSize` rows, 1000 by default, so a large result does not fill the memory:

```dart
await for (MysqlNativeResult chunk
    in pool.stream('SELECT * FROM logs', chunkSize: 1000)) {
  print(chunk.rows.length);
}
```

Stop the loop with `break` to stop the query. Do not pause a stream for longer than the `net_write_timeout` of the server (60 s by default). In the ORM, use [`cursor()`](query-builder.md#streaming-results).

### Sharing and closing a pool

Isolates that call `open` with the same settings get the same pool, so `maxConnections` is the limit for the process.

`pool.handle` works in every isolate of the process. Open the same pool there with `MysqlNativePool.fromHandle(handle)`. Call `close()` one time for each `open`, in the isolate that called `open`. The last `close()` disconnects the pool for all isolates. A pool from `fromHandle` can not close the shared pool:

```dart
MysqlNativePool other = MysqlNativePool.fromHandle(pool.handle);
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
- [Native Postgres driver](postgres-native.md): the Postgres driver.
- [Performance: database drivers](../digging-deeper/performance.md#database-drivers): driver speed.
