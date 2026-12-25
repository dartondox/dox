---
icon: lucide/square-terminal
---

# Dox CLI

The `dox` CLI creates projects and files, runs the dev server, builds for production and runs migrations.

This page is a short tour. Run `dox help` to see all commands, or `dox help <command>` for one command. The [CLI reference](../reference/cli.md) has each command and option.

## Setup

To install the CLI, see [Installation](../getting-started/installation.md#install-the-cli).

### Updating the CLI

`dox update` installs the newest version with the same major version as your CLI:

```bash
dox update
```

To remove the CLI, run `dart pub global deactivate dox`.

To move an app to the newest Dox packages, see [`dox project:upgrade`](../reference/cli.md#dox-projectupgrade).

## Creating a project

`dox create` makes a project from the [dox-sample](https://github.com/dartondox/dox-sample) template, with a `.env` and a new `APP_KEY`:

```bash
dox create new_blog
cd new_blog
dart pub get
dox serve
```

## Running the dev server

`dox serve` (or `dox s`) starts your app and runs `build_runner watch`:

```bash
dox serve
```

A saved change in `lib/` goes live with no restart. If the new code does not compile, the old code goes on and `dox serve` shows the error.

Data in memory, like a memory cache or a static value, starts empty after each change.

For the options and the changes that restart the server, see [`dox serve`](../reference/cli.md#dox-serve).

### Debugging

The server prints the VM service link. Open it in a browser to get DevTools, the debugger and the profiler.

## Building for production

`dox build` builds a native (AOT) bundle into `build/bundle`. Run the server from there:

```bash
dox build
cd build/bundle
./bin/server
```

See [Deployment](deployment.md#build).

## Creating files

The `make:*` commands write new files with the right names and folders. So `BlogPost` makes `blog_post.controller.dart` with the class `BlogPostController`. For the options of each command, see [Create files](../reference/cli.md#create-files).

After `make:controller` or `make:dto`, run `dox build_runner:build`, or keep `dox serve` running.

### Controllers

`make:controller` writes a controller in `lib/app/http/controllers`:

```bash
dox make:controller Blog
dox make:controller Blog -r             # all resource methods
dox make:controller Blog --api          # no create and edit methods
dox make:controller Blog --model=Post   # the methods use the Post model
```

### Models

`make:model` writes a model. The options also make the files that belong to it:

```bash
dox make:model Blog -m      # model and a create_blogs_table migration
dox make:model Blog -mcr    # model, migration, resource controller
dox make:model Blog -a      # model, migration, factory, seeder, controller
```

### Migrations

`make:migration` writes a Dart migration. Add `--sql` for a `.sql` file:

```bash
dox make:migration create_blogs_table
dox make:migration create_blogs_table --sql
```

### Mail and views

`make:mail` writes a mailable in `lib/app/mail` and its view. `make:view` writes a `.dox.html` view:

```bash
dox make:mail Welcome
dox make:mail Invoice --no-view # a plain text body
dox make:view pages/about       # resources/views/pages/about.dox.html
```

### Tests

`make:test` writes a test that starts the app with `DoxTestClient`. Add `--unit` for a plain test:

```bash
dox make:test Ping              # test/ping_test.dart
dox make:test Math --unit       # test/math_test.dart
```

### Other files

Make a middleware, a DTO and other files:

```bash
dox make:middleware Auth     # lib/app/http/middleware/auth.middleware.dart
dox make:dto CreateBlog      # lib/app/dtos/create_blog/create_blog.dto.dart
dox make:serializer Blog     # lib/app/serializers/blog.serializer.dart
dox make:provider Cache      # lib/providers/cache_provider.dart
dox make:command send_report # run it with dox app:send-report
```

### A full feature

`make:feature` writes the models, migrations, DTOs, controllers, routes and tests from a spec file:

```bash
dox make:feature specs/orders.yaml
```

See [Generate a feature](make-feature.md).

## Listing routes

`dox route:list` prints every route of the app. Add `--json` for JSON output:

```bash
dox route:list
```

## Describing the app

`dox describe` prints your app as JSON: the routes, the models, the Dox packages and the migrations. An AI agent can run it to learn your app before it changes the code:

```bash
dox describe
```

## Running migrations

The migration commands read the database settings of `.env`. See [Database](../database/index.md#configuration).

Run new migrations with `migration:run` (or `migrate`). `migration:status` shows which ones ran:

```bash
dox migration:run
dox migration:status
```

### Rolling back migrations

`migration:rollback` undoes the last batch. `--step` undoes the last N migrations, and `--batch` undoes one batch:

```bash
dox migration:rollback
dox migration:rollback --step=2
dox migration:rollback --batch=3
```

### Resetting the database

`migration:reset` undoes all migrations. `migration:refresh` undoes all, then runs them again. `migration:fresh` drops all tables, then runs all migrations:

```bash
dox migration:reset
dox migration:refresh
dox migration:fresh
```

Add `--seed` to `migration:run`, `migration:refresh` or `migration:fresh` to also run the seeders. See [Migration](../database/migration.md).

## Running the queue and the scheduler

The `queue:` and `schedule:` commands run the worker file and the scheduler file of your app:

```bash
dox queue:work
dox schedule:work
```

See [Queue](queue.md#running-the-worker) and [Scheduler](scheduler.md).

## Next steps

- [CLI reference](../reference/cli.md): every command and option.
- [Add a package](../getting-started/add-a-package.md): `dox add`.
- [Generate a feature](make-feature.md): a full API from a spec file.
- [Package commands](package-commands.md): commands that come from a package.
