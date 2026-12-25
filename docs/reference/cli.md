---
icon: lucide/terminal
---

# CLI

This page lists every `dox` command, with its options and the files it writes.

Run `dox help` to list the commands, and `dox help <command>` to see one. These rules apply to all commands:

- A name becomes snake_case for the file and PascalCase for the class. So `BlogPost` and `blog_post` give the same result.
- A `make:*` command never overwrites a file. If the file exists, it shows `<name> already exists` and stops.
- Many `make:*` commands also have a `create:*` name, like `create:model`.
- Packages and your app can add commands. See [Package commands](#package-commands).

## Project

### `dox create`

```
dox create <project_name> [--version <version>]
```

Makes a new project from the [dox-sample](https://github.com/dartondox/dox-sample) repo.

| Option | Meaning |
| --- | --- |
| `--version <v>` (or `--v`) | A release tag of dox-sample to clone. The default is the newest release with the same major version as the CLI. |

It clones the template into a new snake_case folder, puts your project name in the files, and makes a `.env` with a new random `APP_KEY`. It needs curl and git.

### `dox add`

```
dox add <package> [--dev] [options]
```

Adds a Dox package and runs its `<package>:install` command with your options, like `dox add orm --driver=postgres`. See [Add a package](../getting-started/add-a-package.md).

### `dox serve`

```
dox serve [--no-reload] [--ignore-build-runner]
dox s
dox server
```

Starts the dev server and `build_runner watch`. A saved change goes live with no restart. To change the port, set `APP_PORT`, like `APP_PORT=9000 dox serve`.

| Option | Meaning |
| --- | --- |
| `--no-reload` | Every change restarts the server. |
| `--ignore-build-runner` | Do not start `dart run build_runner watch`. |

| Changed | Result |
| --- | --- |
| A file in `lib/`: also routes, providers, config and generated files | The new code goes live in approximately 0.3 to 0.5 seconds, or 1 to 2 seconds when build_runner must run. The old code answers its open requests, then stops. |
| Code that does not compile or does not start | Nothing changes. The old code goes on, and `dox serve` shows the error. |
| `bin/`, `db/` or a new package | The server restarts. |
| An app that opens a port of its own | The server restarts at each change. |
| A change on Windows | The server restarts. |

- Data in memory, like a memory cache or a static value, starts empty after each change.
- `dox serve` uses one isolate when the app does not set a number. To use more, set `APP_TOTAL_ISOLATE` in the starter app, or `totalIsolate` in `AppConfig`.
- Under `dox serve`, `Platform.script` is not `bin/server.dart`. To find a file of your project, use `Directory.current`.

The server shows a VM service link at start. Open it for DevTools, or attach VS Code with "Dart: Attach to Dart Process".

### `dox build`

```
dox build
```

Compiles the app to a native binary for production, in `build/bundle`. It runs build_runner, then `dart build cli`. Run the app with `cd build/bundle && ./bin/server`.

| Path | What |
| --- | --- |
| `build/bundle/bin/server` | the native binary, no Dart SDK needed |
| `build/bundle/bin/queue` | the queue worker, when `bin/queue.dart` exists |
| `build/bundle/bin/schedule` | the scheduler, when `bin/schedule.dart` exists |
| `build/bundle/lib/` | native libraries from build hooks (SQLite, `dox_http_server`, `dox_http_native`, ...). On Linux, it also has the code of each program. |
| `build/bundle/db/` | your migrations and seeders. SQLite files are not copied. |
| `build/bundle/.env.example` | copy it to `.env` or set real env vars |

Do not use `dart compile exe`, because it cannot build the native libraries.

### `dox build_runner:build` and `dox build_runner:watch`

```
dox build_runner:build
dox build_runner:watch
```

Run `dart run build_runner build` one time, or `dart run build_runner watch`. The build command shows a short output.

### `dox key:generate`

```
dox key:generate [--show] [--force]
```

Writes a random 32 character key to `APP_KEY` in the `.env` file. The file must exist.

| Option | Meaning |
| --- | --- |
| `--show` | Print a new key and write nothing. |
| `--force` | Do not ask in production. |

A new key logs out all users. So when `APP_ENV=production`, the command asks first.

### `dox env:generate`

```
dox env:generate
```

Writes `lib/config/env.dart`, the typed env class, from `.env.example`. Run `dart run build_runner build` after it. The type of each getter comes from the example value:

| Value in `.env.example` | Getter |
| --- | --- |
| a whole number, like `3000` | `int get x => 3000;` |
| `true` or `false` | `bool get x => true;` |
| empty | `String? get x;` |
| any other text | `String get x;` (required) |

A `#` comment line above a key becomes its doc comment.

### `dox env:check`

```
dox env:check [--expand]
```

Checks the real environment and `.env` with your `AppEnv` class. It shows `The env is valid.`, or each missing or bad key and exits with code 1. It needs `lib/config/env.dart` and a `name:` in `pubspec.yaml`.

| Option | Meaning |
| --- | --- |
| `--expand` | Check with `envExpand` on. See [Use one value in another](../digging-deeper/env.md#use-one-value-in-another). |

### `dox openapi:generate`

```
dox openapi:generate [dir]
```

Writes `openapi.json` and `openapi.yaml` into `dir` (default `storage/openapi`). If your app has a `bin/openapi.dart`, the command runs that file. See [OpenAPI](../packages/openapi.md#write-the-files).

### `dox client:generate`

```
dox client:generate <file>
```

Writes a typed client for the routes of the app into `file`. A `.dart` file is for Flutter and Dart, and a `.ts` file is for TypeScript, like `dox client:generate ../app/lib/api.dart`. It replaces only a file that Dox made. See [API client](../packages/api-client.md).

### `dox update`

```
dox update
```

Installs the newest CLI with the same major version. It needs curl.

### `dox project:upgrade`

```
dox project:upgrade [--dry-run]
```

Moves your app to the newest Dox. Use it when a new Dox is available and your app has older package versions. Commit your work first, so that `git diff` shows each change.

```bash
dox update                       # the newest CLI
cd my_app
dox project:upgrade --dry-run    # show the plan, change nothing
dox project:upgrade
dart test
```

| Option | Meaning |
| --- | --- |
| `--dry-run` | Show the new versions and the steps, and change nothing. |

The command does these steps:

1. It writes the newest versions of the Dox packages that work together in `pubspec.yaml`. A package from a path or from git stays as it is.
2. For an older app with the database queue, it adds `dox_queue_database`. It then changes the queue provider and the queue migration. It also changes the old builder name in `build.yaml`.
3. It runs build_runner, if your app uses it.
4. It runs `dart analyze`.
5. It shows a list with the title `Check these by hand:`.

The command does not correct the items of the list. Each item is a change in Dox that can change how your app works. For example:

- The default server changed. To go back to the native server, set `DOX_SERVER=native`.
- Code that needs the native server, with its file and line.
- A health check that sends no Host header gets 400.
- A queue provider that the command did not find.

The exit code is 1 in these conditions:

| Condition | Result |
| --- | --- |
| Your app can not get the newest Dox. | The command puts `pubspec.yaml` and `pubspec.lock` back. |
| build_runner or `dart analyze` finds an error. | The new versions stay. Save the list of step 5, because a second run does not show all of it. Correct the error, then run the command again. |

If you stop the command before it is complete, put your files back with git and start again.

The command upgrades only an app with the same major version as the CLI. It does not upgrade an app in a pub workspace.

### `dox version`

```
dox version
dox v
dox -v
dox --version
```

Prints the CLI version.

### `dox help`

```
dox help [command]
dox --help
dox -h
```

Without a command, it lists every command. With a command, it prints its usage, options and aliases.

## Create files

### `dox make:controller`

```
dox make:controller <name> [-r|--resource] [--api] [--model=<model>]
```

Writes `lib/app/http/controllers/<name>.controller.dart`. A `Controller` at the end of the name is removed.

| Option | Meaning |
| --- | --- |
| `-r` or `--resource` | A resource controller with `index`, `create`, `store`, `show`, `edit`, `update`, `destroy`. |
| `--api` | A resource controller without `create` and `edit`, the two form pages. `Route.resource` makes no route for them. |
| `--model=<model>` or `--model <model>` | A resource controller that uses the model. `index` returns all rows, and `store` creates a row from `req.body`. The other methods take the model as a parameter, so [route model binding](../the-basic/dependency-injection.md#route-model-binding) loads it. |

`--api` and `--model` each make a resource controller, also with no `-r`. Run `dart run build_runner build` after it, to add the controller to the container.

### `dox make:middleware`

```
dox make:middleware <name>
```

Writes `lib/app/http/middleware/<name>.middleware.dart`: a class `<Name>Middleware implements IDoxMiddleware` with a `handle` method that returns the request. A `Middleware` at the end of the name is removed.

### `dox make:dto`

```
dox make:dto <name>
```

Writes `lib/app/dtos/<name>/<name>.dto.dart`: a `@Dto()` class with one name field. A `Dto` at the end of the name is removed. Run `dox build_runner:build` after it. See [DTOs](../the-basic/dto.md).

### `dox make:serializer`

```
dox make:serializer <name>
```

Writes `lib/app/serializers/<name>.serializer.dart`: a class `<Name>Serializer extends Serializer<<Name>>` that imports the model. A `Serializer` at the end of the name is removed.

### `dox make:provider`

```
dox make:provider <name>
```

Writes `lib/providers/<name>_provider.dart`: a class `<Name>Provider extends DoxProvider` with an empty `setup()` and an optional `shutdown()`. A `Provider` at the end of the name is removed. Run `dox build_runner:build` after it. See [Providers](../digging-deeper/providers.md).

### `dox make:command`

```
dox make:command <name>
```

Writes `lib/app/commands/<name>_command.dart`: a class `<Name>Command extends Command`. A `Command` at the end of the name is removed. The command name is `app:<name>`, with `-` for `_`: `dox make:command send_report` makes `app:send-report`.

It adds the class to `lib/app/commands/commands.dart`, and `dox: commands:` to `pubspec.yaml`. Then run `dart pub get`. If a file has a shape that it does not know, it changes nothing and shows what to add. See [Package commands](../digging-deeper/package-commands.md#add-a-command-to-your-app).

### `dox make:mail`

```
dox make:mail <name> [--no-view]
```

| Form | Writes |
| --- | --- |
| plain | `lib/app/mail/<name>_mail.dart` and the view `resources/views/emails/<name>.dox.html` |
| `--no-view` | `lib/app/mail/<name>_mail.dart` only, with a plain text body |

The class is `<Name>Mail extends Mailable`, with the recipient `Address` in its constructor. A `Mail` at the end of the name is removed. It tells you when `pubspec.yaml` needs `dox_mailer` or `dox_view`. See [Mail](../digging-deeper/mail.md#mailables).

### `dox make:view`

```
dox make:view <name>
```

Writes `resources/views/<name>.dox.html` with a small sample. A `/` in the name makes a folder: `Pages/About` gives `resources/views/pages/about.dox.html`. See [Views](../the-basic/views.md).

### `dox make:test`

```
dox make:test <name> [--unit]
```

| Form | Writes |
| --- | --- |
| plain | `test/<name>_test.dart` that starts the app with `DoxTestClient` and checks GET `/ping`. |
| `--unit` | `test/<name>_test.dart` with a plain `package:test` test. |

A `Test` at the end of the name is removed. See [Testing](../digging-deeper/testing.md).

### `dox make:model`

```
dox make:model <name> [-m] [-c] [-r] [-f] [-s] [-a] [--api]
dox create:model <name> [-m] [-c] [-r] [-f] [-s] [-a] [--api]
```

Writes `lib/app/models/<name>/<name>.model.dart`, a `@DoxModel` class. The table name is the plural snake_case name, so `BlogPost` gives blog_posts.

| Option | Meaning |
| --- | --- |
| `-m` or `--migration` | Also make a `create_<table>_table` migration. |
| `-c` or `--controller` | Also make a plain controller, `<name>.controller.dart`. |
| `-r` or `--resource` | Also make a resource controller that uses the model. |
| `--api` | Also make a resource controller without `create` and `edit`, that uses the model. |
| `-f` or `--factory` | Also make a factory, `db/factories/<name>.factory.dart`. |
| `-s` or `--seed` | Also make a seeder, `db/seeders/<name>.seeder.dart`. |
| `-a` or `--all` | Also make the migration, the factory, the seeder and a resource controller. |

You can join short options: `-mcr` is the same as `-m -c -r`. Each extra file is the same as the file from its own command:

| Command | Same file as |
| --- | --- |
| `dox make:model Post -m` | `dox make:migration create_posts_table` |
| `dox make:model Post -c` | `dox make:controller Post` |
| `dox make:model Post -r` | `dox make:controller Post -r --model=Post` |
| `dox make:model Post --api` | `dox make:controller Post --api --model=Post` |
| `dox make:model Post -f` | `dox make:factory Post` |
| `dox make:model Post -s` | `dox make:seeder Post` |

If the model file exists, the command makes no file. If an extra file exists, only that file is skipped.

### `dox make:feature`

```
dox make:feature <spec.yaml> [--dry-run]
```

Writes the models, migrations, DTOs, controllers, routes and tests of a YAML spec file. It needs `dox add orm`. Run `dox build_runner:build` after it.

| Option | Meaning |
| --- | --- |
| `--dry-run` | List the files and write nothing. |

It writes only the files that are not there, so you can add a model to the spec and run it again. See [Generate a feature](../digging-deeper/make-feature.md) for the spec format.

### `dox make:migration`

```
dox make:migration <name> [--sql]
dox create:migration <name> [--sql]
```

| Option | Meaning |
| --- | --- |
| `--sql` | Make a `.sql` file with `-- up` and `-- down` sections in place of a Dart class. |

Writes `db/migration/<yyyy>_<mm>_<dd>_<hhmmss>_<name>.dart` (or `.sql`). Migrations run in file name order. For a Dart migration, it also updates `db/migration/migrations.dart`, and makes `bin/migrate.dart` if it is missing. The code depends on the name:

| Name | `up()` | `down()` |
| --- | --- | --- |
| `create_<table>_table` | `schema.create('<table>', ...)` with `id()` and `timestamps()` | `schema.dropIfExists('<table>')` |
| `<x>_to_<table>_table` (also `from`, `in`, `on`) | `schema.table('<table>', ...)` | `schema.table('<table>', ...)` |
| anything else | a comment | a comment |

## Routes

### `dox route:list`

```
dox route:list [--json]
```

Shows each route of the app: method, path, name, handler and middleware.

```
METHOD  PATH           NAME  HANDLER             MIDDLEWARE
GET     /api/ping            ApiController.pong  LogMiddleware
GET     /ping                WebController.pong  LogMiddleware
GET     /docs                serve
GET     /openapi.json        serve
GET     /openapi.yaml        serve

5 routes
```

| Option | Meaning |
| --- | --- |
| `--json` | Print the same data as one JSON list. |

```bash
dox route:list --json
```

```json
[{"method":"GET","path":"/api/ping","name":null,"handler":"ApiController.pong","middleware":["LogMiddleware"]}]
```

Providers do not run, so a route that a provider adds, like the Socket.IO mount, is not in the list. A function with no name shows as Closure. A fallback route has the method FALLBACK, and a mount has the method MOUNT. A `Route.staticFiles` folder has the method STATIC.

## App description

### `dox describe`

```
dox describe [part] [--model=<name>] [--pretty]
```

Prints your app as JSON, for an AI agent or a script. This command needs `dox_builder` 3.3.0 or later for the models.

| Part | What it has |
| --- | --- |
| `routes` | Each route with its handler, middleware, file, path parameters (`params`), request and response. The part also has the `schemas` that the routes use. |
| `models` | Each `@DoxModel` with its table, fields, relations, computed getters and scopes. |
| `packages` | The Dox packages of the app and their versions. |
| `migrations` | The files in `db/migration`. The command does not connect to the database. |

If you do not give a part, the JSON has all the parts. For a large app, get one part at a time.

| Option | Meaning |
| --- | --- |
| `--model=<name>` | Print only the model with this name. |
| `--pretty` | Print the JSON with line breaks and spaces. |

```bash
dox describe models
dox describe --model=Post --pretty
```

```json
{
  "dox": { "describe": 1, "app": "blog", "stale": false },
  "models": [
    {
      "name": "Post",
      "table": "posts",
      "primary_key": "id",
      "timestamps": true,
      "soft_deletes": false,
      "file": "lib/app/models/post/post.model.dart",
      "fields": [
        { "name": "id", "column": "id", "type": "int", "nullable": false },
        { "name": "title", "column": "title", "type": "String", "nullable": true }
      ],
      "relations": [
        {
          "name": "author",
          "type": "BelongsTo",
          "model": "User",
          "foreign_key": "user_id",
          "local_key": "id",
          "defaults": ["foreign_key", "local_key"]
        }
      ],
      "computed": [],
      "scopes": [],
      "hidden": [],
      "visible": []
    }
  ]
}
```

- `describe` is the version of the format.
- `defaults` lists the names that are not in your code. The ORM makes these names, and the flags `pluralTableNames` and `belongsToKeyFromRelation` can change them.
- `table`, `hidden` or `visible` is `null` when your code calculates the value. Read the model file to find it.
- `stale` is `true` when a file in `lib/` is newer than the last build. Run `dox build_runner:build`, then run the command again.

The models come from `lib/generated/describe.g.json`, which `dox_builder` writes. The routes come from your app, as in [`dox route:list`](#dox-routelist). Thus a route that a provider adds is not in the list.

If the routes or the models do not load, that part is `null`. The command then shows the error and gives exit code 1.

## Migrations

These commands run `bin/migrate.dart` of your app, and make it if it is missing. The CLI runs `.sql` migrations itself. The database comes from `DATABASE_URL`, or from the `DB_*` keys. See [Environment variables](env.md).

| Command | Aliases | What it does |
| --- | --- | --- |
| `dox migration:run` | `dox migrate` | Run the migrations that did not run yet. |
| `dox migration:rollback [--step=<count>] [--batch=<number>] [--force]` | `dox migrate:rollback` | Undo the last batch, the last `<count>` migrations, or only batch `<number>`. Give `--step` or `--batch`, not both. |
| `dox migration:reset [--force]` | `dox migrate:reset` | Undo every migration. |
| `dox migration:refresh [--seed] [--force]` | `dox migrate:refresh` | Undo every migration, then run them all again. |
| `dox migration:fresh [--seed] [--force]` | `dox migrate:fresh` | Drop every table, then run all migrations. |
| `dox migration:status` | `dox migrate:status` | Print which migrations ran, and their batch. |

`--seed` runs `dox db:seed` after the migrations. When `APP_ENV=production`, the commands that undo or drop ask first, and `--force` skips the question.

## Factories and seeders

| Command | Aliases | What it does |
| --- | --- | --- |
| `dox make:factory <model>` | `dox create:factory` | Make `db/factories/<model>.factory.dart`. It imports the model with the package name of `pubspec.yaml`. |
| `dox make:seeder <name>` | `dox create:seeder` | Make `db/seeders/<name>.seeder.dart`. It updates `db/seeders/seeders.dart`, and makes `bin/seed.dart` when it is missing. |
| `dox db:seed [--class=<name>]` | | Run the seeders with `bin/seed.dart`. The default seeder is `DatabaseSeeder`. |

## Queue

These commands run `bin/queue.dart` of your app. Ctrl+C and SIGTERM go to the worker, so it can finish its job before it stops.

| Command | Runs | What it does |
| --- | --- | --- |
| `dox make:job <name>` | | Make `lib/app/jobs/<name>.job.dart` with a `@Job()` class that extends `DoxJob`. It makes `bin/queue.dart` when it is missing. Run `dox build_runner:build` after it. |
| `dox queue:work [flags]` | `bin/queue.dart work [flags]` | Run the worker. |
| `dox queue:failed` | `bin/queue.dart failed` | List the failed jobs. |
| `dox queue:retry <id\|all>` | `bin/queue.dart retry <id\|all>` | Put one failed job, or all of them, back on the queue. |
| `dox queue:forget <id>` | `bin/queue.dart forget <id>` | Delete one failed job. |
| `dox queue:flush` | `bin/queue.dart flush` | Delete all failed jobs. |
| `dox queue:clear [queue]` | `bin/queue.dart clear [queue]` | Delete the jobs of a queue. The default queue is `default`. |
| `dox queue:restart` | `bin/queue.dart restart` | Make the running workers stop after their current jobs. The workers must share the cache store. |
| `dox queue:prune-failed [--hours=N]` | `bin/queue.dart prune-failed [--hours=N]` | Delete failed jobs older than N hours. The default is 24. |

`dox queue:work` takes `--connection=NAME` for a connection of `QueueConfig.connections`. For the other commands, give the flag to `dart run bin/queue.dart`. Flags of `queue:work`:

| Flag | Default | Meaning |
| --- | --- | --- |
| `--queue=a,b` | `default` | The queues to read, the first one first. |
| `--concurrency=N` | `1` | How many jobs run at the same time in this process. |
| `--once` | off | Run one job, then stop. |
| `--tries=N` | `1` | How many times a job may run before it is marked as failed. A job can set its own `tries`. |
| `--timeout=S` | `60` | Seconds a job may run. |
| `--sleep=S` | `3` | Seconds to wait when the queues are empty. |
| `--stop-when-empty` | off | Stop when the queues are empty. |
| `--timeout-grace=S` | none | After a timeout, wait up to `S` seconds for the old run to end before the next try. |
| `--backoff=S[,S...]` | retry at once | Seconds to wait before a retry of a job with no backoff. One value for each retry. |
| `--max-jobs=N` | no limit | Stop after N jobs. |
| `--max-time=S` | no limit | Stop after `S` seconds. |
| `--memory=MB` | no limit | Stop when the process uses more memory. |
| `--max-sleep=S` | off | When the queues stay empty, double the sleep up to `S` seconds. |

This is the `bin/queue.dart` of a new project:

```dart
import 'dart:io';

import 'package:dox_queue/dox_queue.dart';
import 'package:<app>/config/app.dart';

Future<void> main(List<String> args) async {
  exitCode = await QueueWorker(app: appConfig).run(args);
}
```

## Schedule

These commands run `bin/schedule.dart` of your app.

| Command | Runs | What it does |
| --- | --- | --- |
| `dox schedule:work` | `bin/schedule.dart work` | Run the scheduler and keep it running. |
| `dox schedule:run` | `bin/schedule.dart run` | Run the tasks that are due now, once. |
| `dox schedule:list` | `bin/schedule.dart list` | List the scheduled tasks. |
| `dox schedule:test <name>` | `bin/schedule.dart test <name>` | Run one task now. |
| `dox schedule:clear-cache` | `bin/schedule.dart clear-cache` | Remove the `withoutOverlapping()` locks that a crash left. Do not run it while a task runs. |

Add tasks in `lib/config/schedule.dart`. These are the two files of a new project:

```dart title="lib/config/schedule.dart"
import 'package:dox_scheduler/dox_scheduler.dart';

ScheduleConfig scheduleConfig = const ScheduleConfig();

void schedule(Schedule s) {
  // s.call('cleanup', cleanup).dailyAt('02:00');
}
```

```dart title="bin/schedule.dart"
import 'dart:io';

import 'package:dox_scheduler/dox_scheduler.dart';
import 'package:<app>/config/app.dart';
import 'package:<app>/config/schedule.dart';

Future<void> main(List<String> args) async {
  exitCode = await SchedulerRunner(
    schedule: schedule,
    app: appConfig,
    config: scheduleConfig,
  ).run(args);
}
```

See [Scheduler](../digging-deeper/scheduler.md) for the task methods, and [Queue](../digging-deeper/queue.md) for jobs.

## Package commands

A package can add commands to the CLI. They show in `dox help` when the package is in your `pubspec.yaml`. See [Package commands](../digging-deeper/package-commands.md).

| Command | Package | What it does |
| --- | --- | --- |
| `dox orm:install` | `dox_orm` | Set up the ORM and migrations. `dox add orm` runs it. |
| `dox auth:install` | `dox_auth` | Set up access token auth. |
| `dox auth:tokens-table` | `dox_auth` | Make a migration for the `auth_access_tokens` table. |
| `dox audit [--json]` | `dox_audit` | Find security problems in the app. See [Audit](../packages/audit.md). |
| `dox audit:install` | `dox_audit` | Write `lib/config/audit.dart`. `dox add audit` runs it. |
| `dox permission:table` | `dox_permission` | Make a migration for the roles and permissions tables. |
| `dox cache:install` | `dox_cache` | Set up the cache stores. |
| `dox cache:table` | `dox_cache_database` | Make a migration for the cache table. |
| `dox queue:install` | `dox_queue` | Set up the queue and `bin/queue.dart`. |
| `dox queue:table` | `dox_queue_database` | Make a migration for the queue tables. |
| `dox scheduler:install` | `dox_scheduler` | Set up the scheduler and `bin/schedule.dart`. |
| `dox mailer:install` | `dox_mailer` | Set up mail. |
| `dox storage:install` | `dox_storage` | Set up file storage. |
| `dox socketio:install` | `dox_socketio` | Set up Socket.IO. |
| `dox view:install` | `dox_view` | Set up views. |
| `dox inertia:install` | `dox_inertia` | Set up Inertia. |
| `dox inertia:start-ssr` | `dox_inertia` | Start the Inertia SSR server. |
| `dox mcp:install` | `dox_mcp` | Set up an MCP server. |
| `dox grpc:install` | `dox_grpc` | Set up gRPC. |
| `dox graphql:install` | `dox_graphql` | Set up GraphQL. |

Flags of `auth:tokens-table`:

| Flag | Meaning |
| --- | --- |
| `--uuid` | The users have uuid ids. Set `uuidIds: true` on `AccessTokenAuthDriver` too. |
| `--string-ids` | The users have text ids. Set `stringIds: true` on `AccessTokenAuthDriver` too. Do not use it with `--uuid`. |
| `--users-table=<table>` | Add a foreign key from `tokenable_id` to this table, with cascade delete. |
| `--users-key=<column>` | The column of `--users-table` for the foreign key. Default: `id`. It does nothing without `--users-table`. |

Flags of `permission:table`:

| Flag | Meaning |
| --- | --- |
| `--uuid` | The users have uuid ids. |
| `--string-ids` | The users have text ids. Do not use it with `--uuid`. |
| `--users-table=<table>` | Add a foreign key from `user_id` to this table, with cascade delete. |
| `--users-key=<column>` | The column of `--users-table` for the foreign key. Default: `id`. It does nothing without `--users-table`. |

See [Permission](../packages/permission.md).

## Command list

| Command | Aliases | Category |
| --- | --- | --- |
| `create` | | Project |
| `add` | | Project |
| `project:upgrade` | | Project |
| `serve` | `server`, `s` | Development |
| `make:controller` | `create:controller` | Development |
| `make:middleware` | `create:middleware` | Development |
| `make:dto` | `create:dto` | Development |
| `make:provider` | | Development |
| `make:command` | | Development |
| `make:mail` | | Development |
| `make:view` | | Development |
| `make:test` | | Development |
| `describe` | | Development |
| `route:list` | | Development |
| `build` | | Build |
| `build_runner:build` | | Build Runner |
| `build_runner:watch` | | Build Runner |
| `make:model` | `create:model` | Generation |
| `make:serializer` | `create:serializer` | Generation |
| `key:generate` | | Generation |
| `env:generate` | | Generation |
| `openapi:generate` | | Generation |
| `client:generate` | | Generation |
| `make:feature` | | Generation |
| `migration:run` | `migrate` | Database |
| `migration:rollback` | `migrate:rollback` | Database |
| `migration:reset` | `migrate:reset` | Database |
| `migration:refresh` | `migrate:refresh` | Database |
| `migration:fresh` | `migrate:fresh` | Database |
| `migration:status` | `migrate:status` | Database |
| `make:migration` | `create:migration` | Database |
| `make:factory` | `create:factory` | Database |
| `make:seeder` | `create:seeder` | Database |
| `make:job` | | Queue |
| `queue:work` | | Queue |
| `queue:failed` | | Queue |
| `queue:retry` | | Queue |
| `queue:forget` | | Queue |
| `queue:flush` | | Queue |
| `queue:clear` | | Queue |
| `queue:restart` | | Queue |
| `queue:prune-failed` | | Queue |
| `schedule:work` | | Schedule |
| `schedule:run` | | Schedule |
| `schedule:list` | | Schedule |
| `schedule:test` | | Schedule |
| `schedule:clear-cache` | | Schedule |
| `db:seed` | | Database |
| `version` | `--version`, `-version`, `v`, `-v`, `--v` | System |
| `update` | | System |
| `env:check` | | System |
| `help` | `--help`, `-h` | System |

## Next steps

- [Dox CLI](../digging-deeper/dox-cli.md): a guide to the commands you use most.
- [Package commands](../digging-deeper/package-commands.md): add your own commands.
