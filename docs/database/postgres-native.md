---
icon: lucide/database-zap
---

# Postgres driver

`dox_postgres_native` is the Postgres driver of Dox. The ORM uses it, so your models and queries need no other code.

## Setup

`dox_orm` brings the driver. Add a Postgres connection to `lib/config/database.dart`:

```dart title="lib/config/database.dart"
'postgres': ConnectionConfig(
  driver: Driver.postgres,
  host: env.dbHost,
  port: env.dbPort ?? 5432,
  user: env.dbUsername,
  password: env.dbPassword,
  database: env.dbName,
  extra: <String, dynamic>{'maxConnectionCount': 10},
  debug: appConfig.isDevelopment,
),
```

For the full file and `DATABASE_URL`, see [Configuration](index.md#configuration).

### Options

Most apps change only these keys of `extra`:

| Key | Default | What it does |
|---|---|---|
| `maxConnectionCount` | 10 | Most connections, for all isolates together. See [Pool settings](index.md#pool-settings). |
| `sslMode` | disable | The TLS mode. See [TLS](#tls). |
| `requestTimeout` | 300 s | The longest time for one request. A `Duration` or a number of seconds. |

## TLS

Use TLS when the database is on another machine. Mode verify-full is the safe one:

```dart
extra: <String, dynamic>{'sslMode': 'verify-full'},
```

| Mode | What it does |
|---|---|
| disable | No TLS. The default. |
| prefer | TLS when the server has it. No certificate check. |
| require | TLS. No certificate check. `useSSL: true` gives this mode. |
| verify-ca | TLS with a certificate check. Without `sslRootCert`, it also checks the host name. |
| verify-full | TLS with a check of the certificate and the host name. |

If the database has a private CA, as many cloud databases have, set `extra['sslRootCert']` to its PEM file. Then the driver trusts only the certificates in that file. In `DATABASE_URL`, the keys are `sslmode` and `sslrootcert`.

## Values and types

Rows come back with these Dart types. Send the same types as values:

| Postgres | Dart |
|---|---|
| int2, int4, int8 | `int` |
| float4, float8 | `double` |
| numeric, uuid, time | `String` |
| text, varchar, char | `String` |
| bool | `bool` |
| timestamp, timestamptz, date | `DateTime` in UTC |
| interval | `Duration` (a month is 30 days) |
| json, jsonb | the decoded JSON value |
| bytea | `Uint8List` |
| arrays | `List` |

If Postgres can not find the type of a value, add a cast, like `@id::int8`.

## Without Dox

Add the package with `dart pub add dox_postgres_native`. Then open a pool, run a query and close the pool:

```dart
import 'package:dox_postgres_native/dox_postgres_native.dart';

Future<void> main() async {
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

  pool.close();
}
```

Call `close()` only in the isolate that called `open`. For transactions, streams and cancel tokens, see the [API reference](https://pub.dev/documentation/dox_postgres_native/latest/).

## Good to know

- `maxConnectionCount` is the total for the process, not for each isolate.
- When a query times out or is cancelled, the driver also stops it on the server.
- Build a Dox app with `dox build`. Without Dox, use `dart build cli`, because `dart compile exe` stops with an error.
- A server error throws a `PgServerException`. Its `code` is the SQLSTATE, like 23505 for a unique violation. Other errors throw a `PgException`.
- The driver runs on Linux, macOS and Windows.

## More options

| Key of `extra` | Default | What it does |
|---|---|---|
| `sslRootCert` | none | PEM file with the CA certificates for verify-ca and verify-full. |
| `sslWarning` | true | false hides the warning for mode require. |
| `maxConnectionAge` | no limit | Close a connection older than this, when it has no query. |
| `idleTimeout` | no limit | Close a connection not used for this long. |
| `timeZone` | UTC | Time zone of the session. |
| `applicationName` | none | Name of the app in `pg_stat_activity`. |

## Next steps

- [Database](index.md): connections and settings.
- [MySQL driver](mysql-native.md): the MySQL driver.
