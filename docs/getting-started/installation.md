---
icon: lucide/download
---

# Installation

Install the Dox CLI, make a new project and start the server.

Dox needs Dart 3.13 or newer. `dox create` also needs git.

## Install the CLI

The `dox` CLI makes projects, runs the server and makes files. Install it with pub:

```bash
dart pub global activate dox
```

Make sure that it works:

```bash
dox version
```

If the shell shows "dox: command not found", the pub bin folder is not in your path. Add this line to `~/.bashrc` or `~/.zshrc`, then open a new terminal:

```bash
export PATH="$PATH":"$HOME/.pub-cache/bin"
```

## Create a new project

Give `dox create` the name of your app, then get the packages:

```bash
dox create new_blog
cd new_blog
dart pub get
```

The project has a `.env` file with a new app key. It uses SQLite, so you do not install a database. To use Postgres or MySQL, see [Database](../database/index.md).

## Add Dox to a Dart project

In a Dart project that you have, add the packages with `dart pub add`:

```bash
dart pub add dox_core dox_orm dox_migration
dart pub add dev:dox_builder dev:build_runner
```

## Start the server

Start the server in dev mode:

```bash
dox s
```

A saved change in `lib/` goes live with no restart. The server uses the port in `APP_PORT` (default 3000). Call the first route:

```bash
curl localhost:3000/ping
```

```text
pong
```

For the options of the command, see [`dox serve`](../reference/cli.md#dox-serve). For production, build a native binary with `dox build`. See [Deployment](../digging-deeper/deployment.md).

## Start the server with Docker

The starter project has a Docker setup with a Postgres database. The project skips the Postgres driver, so first remove the `dox_postgres_native:` line and the `skip: true` line below it from `pubspec.yaml`. See [Skip unused drivers](../database/index.md#skip-unused-drivers).

Then start the app, a queue worker and the database:

```bash
docker compose up -d --build
```

To run only the database in Docker and the app with `dox s`, start only the database:

```bash
docker compose up -d postgres
```

Then set `DB_CONNECTION=postgres` and `DB_NAME=dox` in `.env`.

## Run the code generator

Dox makes code for models and DTOs with build_runner. `dox s` runs it. To run it alone:

```bash
dox build_runner:watch   # runs again on each file change
dox build_runner:build   # runs one time
```

## Next steps

- [Build a blog API](../tutorial/index.md): a full app, step by step.
- [Add a package](add-a-package.md): add a feature with one command.
- [AI agents](ai-agents.md): give your AI coding agent the real Dox API.
- [CLI](../reference/cli.md): all commands of the CLI.
