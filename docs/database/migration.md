---
icon: lucide/git-compare-arrows
---

# Migration

A migration changes your database schema step by step, with an `up` method that makes the change and a `down` method that undoes it.

You write migrations in Dart with the [schema builder](schema.md), so one migration works on Postgres, MySQL, MariaDB and SQLite. Plain `.sql` migrations work too.

## Setup

The migration commands use the database of your `.env`. See [Environment values](index.md#environment-values).

### ORM flags in migrations {#database-settings}

The migrator does not start the ORM, so it does not know your [ORM flags](index.md#orm-flags). Pass them to each `Migrator` that you make, in `bin/migrate.dart` and in `bin/server.dart`. If only one of them has the flags, the two can make different column types:

```dart title="bin/migrate.dart"
Future<void> main(List<String> args) async {
  exitCode = await Migrator(
    migrations: migrations,
    flags: databaseConfig.flags,
  ).run(args);
}
```

## Generating migrations

`make:migration` makes a new migration file:

```bash
dox make:migration create_users_table
```

This makes `db/migration/<date>_create_users_table.dart`. Dox also writes the list of migrations in `db/migration/migrations.dart`. Do not edit it.

The name decides what the file has:

| Name | The file has |
|---|---|
| `create_users_table` | `schema.create('users', ...)` in `up`, and `dropIfExists('users')` in `down` |
| `add_avatar_to_users_table` (also `_from_`, `_in_`, `_on_`) | `schema.table('users', ...)` in `up` and `down` |
| any other name | empty `up` and `down` |

`dox make:model Blog -m` makes a model and its `create_blogs_table` migration.

## Migration structure

`up` adds tables, columns or indexes. `down` undoes what `up` did:

```dart title="db/migration/2026_10_21_120000_create_users_table.dart"
import 'package:dox_migration/dox_migration.dart';

class CreateUsersTable extends Migration {
  @override
  Future<void> up(Schema schema) async {
    await schema.create('users', (Table table) {
      table.id();
      table.string('email').unique();
      table.timestamps();
    });
  }

  @override
  Future<void> down(Schema schema) async {
    await schema.dropIfExists('users');
  }
}
```

See [Schema](schema.md) for all column types.

### Running raw SQL

`schema.driver` runs SQL on the connection and transaction of the migration:

```dart
await schema.driver.execute("UPDATE users SET role = 'admin' WHERE id = 1");
```

Do not use models or `QueryBuilder` in a migration, because they use another connection.

## Running migrations

`migration:run` runs the migrations that did not run yet. `dox migrate` is the short name:

```bash
dox migration:run
dox migrate --seed # also run the seeders
```

If a migration fails, the command shows its name and exits with code 1. The later migrations do not run.

### Checking the status

`migration:status` shows each migration, its batch, and if it ran:

```bash
dox migration:status
```

Dox keeps the migrations that ran in the `dox_db_migration` table.

### Rolling back migrations

`migration:rollback` undoes the last batch: the migrations of one run. `--step` undoes a number of migrations, and `--batch` undoes one batch:

```bash
dox migration:rollback
dox migration:rollback --step=2
dox migration:rollback --batch=3
```

`migration:reset` undoes all migrations:

```bash
dox migration:reset
```

### Refreshing the database

`migration:refresh` undoes all migrations and runs them again. `migration:fresh` drops all tables and runs all migrations:

```bash
dox migration:refresh
dox migration:fresh --seed
```

!!! warning
    `migration:fresh` also drops tables that no migration made. Do not run it on a database that you share with other apps.

### Running in production

With `APP_ENV=production`, the commands that drop tables ask first. `--force` skips the question:

```bash
dox migration:fresh --force
```

With no terminal, like in CI, they print a warning and run.

### Run on server start

The AOT server binary can run the migrations itself. The app template already does this:

```dart title="bin/server.dart"
import 'package:dox_core/dox_core.dart';
import 'package:dox_migration/dox_migration.dart';
import 'package:my_app/config/app.dart';
import 'package:my_app/config/database.dart';

import '../db/migration/migrations.dart';

void main() async {
  Dox().initialize(appConfig);
  await Migrator(
    migrations: migrations,
    config: databaseConfig.getConnectionConfig(),
    flags: databaseConfig.flags,
  ).migrate();
  await Dox().startServer();
}
```

It uses the config of the app, so it works without `.env`. The `flags` line gives it your [ORM flags](#database-settings). If you have `.sql` migrations, keep the `db/migration` folder next to the binary.

## Transactions

Each migration runs in one transaction. On Postgres and SQLite, a failed migration undoes all its changes.

!!! warning "MySQL"
    On MySQL and MariaDB, CREATE, ALTER and DROP save right away. If a migration fails half way, these changes stay. Keep each MySQL migration to one table change.

For SQL that can not run in a transaction, like `CREATE INDEX CONCURRENTLY`, set `withinTransaction` to false:

```dart
class AddSearchIndex extends Migration {
  @override
  bool get withinTransaction => false;

  @override
  Future<void> up(Schema schema) async {
    await schema.driver.execute(
      'CREATE INDEX CONCURRENTLY posts_title_index ON posts (title)',
    );
  }

  @override
  Future<void> down(Schema schema) async {
    await schema.driver
        .execute('DROP INDEX CONCURRENTLY posts_title_index');
  }
}
```

On SQLite, foreign key checks are off while a migration runs, so a delete in a migration does not cascade. The migration fails at its end if it leaves a broken foreign key.

## SQL migrations

Use a `.sql` migration for SQL that only one database knows:

```bash
dox make:migration create_blog_table --sql
```

Put the up SQL under a `-- up` line and the down SQL under a `-- down` line:

```sql
-- up
CREATE TABLE IF NOT EXISTS blog (
    id serial PRIMARY KEY,
    title VARCHAR(255) NOT NULL
);

-- down
DROP TABLE IF EXISTS blog
```

Dart and `.sql` migrations run together in file name order. A Dart and a `.sql` migration with the same name is an error.

On SQLite, `id serial PRIMARY KEY` does not make an auto increment id. Use `id INTEGER PRIMARY KEY AUTOINCREMENT`.

<a id="the-migrator-class"></a>

## Running migrations from code {#running-from-code}

Each command is also a method of `Migrator`:

```dart
Migrator migrator = Migrator(migrations: migrations);
await migrator.migrate();
await migrator.rollback(step: 2); // or batch: 3
await migrator.reset();
await migrator.refresh();
await migrator.fresh();

List<MigrationStatus> list = await migrator.status();
Migrator.printStatus(list);
```

A failed migration throws a `MigrationException` with the `migration` name and the `error`.

The migrator reads `.env`. To use another database, pass `config`, or pass `connection` with a driver that is open:

```dart
Migrator(migrations: migrations,
    config: databaseConfig.getConnectionConfig());
Migrator(migrations: migrations, connection: SqlQueryBuilder().dbDriver);
```

`directory` sets the folder of the `.sql` migrations. The default is `db/migration`.

## Next steps

- [Schema](schema.md): all table and column methods.
- [Seeders](seeders.md): put data in the database.
- [Database](index.md): connections and settings.
