---
icon: lucide/database-zap
---

# MySQL driver

`dox_mysql_native` is the MySQL and MariaDB driver of Dox. The ORM uses it, so your models and queries need no other code.

## Setup

`dox_orm` brings the driver. Add a MySQL connection to `lib/config/database.dart`:

```dart title="lib/config/database.dart"
'mysql': ConnectionConfig(
  driver: Driver.mysql, // also for MariaDB
  host: env.dbHost,
  port: env.dbPort ?? 3306,
  user: env.dbUsername,
  password: env.dbPassword,
  database: env.dbName,
  extra: <String, dynamic>{'maxConnectionCount': 10},
  debug: appConfig.isDevelopment,
),
```

For the full file and `DATABASE_URL`, see [Configuration](index.md#configuration).

### Options

Most apps change only these:

| Option | Default | What it does |
|---|---|---|
| `extra['maxConnectionCount']` | 10 | Most connections, for all isolates together. See [Pool settings](index.md#pool-settings). |
| `useSSL` | false | Turn on TLS. See [TLS](#tls). |
| `extra['requestTimeout']` | 300 s | The longest time for one request. A `Duration` or a number of seconds. |

## TLS

Use TLS when the database is on another machine. `useSSL: true` in the `ConnectionConfig` turns it on, with a check of the certificate and the host name:

- The certificate must come from a public CA. For a private CA, open the pool yourself with `sslRootCert`. See [Without Dox](#without-dox).
- For a self-signed certificate in development, set `extra['verifyCertificate']` to false. It stops the check.
- In `DATABASE_URL`, use `?ssl=true`.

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

On MariaDB, only the columns that the server marks as JSON come back decoded, for example columns of the type `JSON`. A plain TEXT column always gives a `String`. For a map or a list in a text column, use [`JsonCast()`](model/casts.md), or `jsonDecode()` on a raw row. In a JSON column on MariaDB, a single value such as `5` or `"a"` stays text.

A JSON column that was made on MariaDB before 10.4.3 does not have the mark, also after you upgrade the server. If `SHOW CREATE TABLE` shows no `json_valid` check for the column, run `ALTER TABLE ... MODIFY ... JSON` on it.

MariaDB before 10.5.2 and some proxies do not send this mark. There, TEXT that holds a JSON object or array comes back decoded.

## Without Dox

Add the package with `dart pub add dox_mysql_native`. Then open a pool, run a query and close the pool:

```dart
import 'package:dox_mysql_native/dox_mysql_native.dart';

Future<void> main() async {
  MysqlNativePool pool = MysqlNativePool.open(
    host: 'localhost',
    user: 'root',
    password: 'password',
    database: 'app',
    secure: true,
    sslRootCert: '/etc/ssl/certs/db-ca.pem', // only for a private CA
  );

  MysqlNativeResult result = await pool.query(
    'SELECT id, name FROM users WHERE id = ?',
    parameters: <Object?>[1],
  );
  print(result.rows); // [{id: 1, name: Ada}]

  pool.close();
}
```

Call `close()` only in the isolate that called `open`. For transactions, streams and cancel tokens, see the [API reference](https://pub.dev/documentation/dox_mysql_native/latest/).

## Good to know

- `maxConnectionCount` is the total for the process, not for each isolate.
- When a query times out or is cancelled, the driver also stops it on the server with `KILL QUERY`. Behind a proxy like ProxySQL, set `extra['serverKill']` to false, because the KILL can reach a different server.
- Without TLS, a login with caching_sha2_password (the default of MySQL 8) uses the TLS library that `dox build` puts in the bundle. A login with sha256_password does not work.
- Build a Dox app with `dox build`. Without Dox, use `dart build cli`, because `dart compile exe` stops with an error.
- Each error throws a `MysqlException`. For a server error, `code` is the MySQL error number, like 1062 for a duplicate key.
- In a url for `MysqlNativePool.fromUrl`, `pool_max` must not be below `pool_min` (10). For less than 10, set the two: `?pool_max=5&pool_min=5`.

## More options

| Option | Where | Default | What it does |
|---|---|---|---|
| `serverKill` | `extra` | true | Stop a cancelled or timed out query on the server. |
| `verifyCertificate` | `extra` | true | false stops the TLS certificate check. Development only. |
| `preparedStatementCacheSize` | `extra` | 100 | Prepared statements kept per connection. |
| `maxConnectionAge` | `extra` | 12 hours | Close a connection older than this, when it has no query. |
| `idleTimeout` | `extra` | 12 hours | Close a connection not used for this long. |
| `pool_max`, `pool_min` | url of `fromUrl` | 100, 10 | Most connections, and the idle connections that `inactive_connection_ttl` keeps. |
| `inactive_connection_ttl` | url of `fromUrl` | off | Seconds after which an idle connection above `pool_min` closes. |
| `stmt_cache_size` | url of `fromUrl` | 32 | Prepared statements kept per connection. |
| `server_kill` | url of `fromUrl` | true | Same as `serverKill`. |
| `reset_connection` | url of `fromUrl` | true | Reset the session when a connection has no query left. |
| `tcp_keepalive` | url of `fromUrl` | off | Milliseconds with no data before a TCP keepalive probe. |

## Next steps

- [Database](index.md): connections and settings.
- [Postgres driver](postgres-native.md): the Postgres driver.
