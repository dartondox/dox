---
icon: lucide/folder-plus
---

# Step 1: Create the project

In this step you make a new Dox project, start the dev server and call the first route.

## 1. Make the project

Install the `dox` command line tool, then make a project with the name blog:

```bash
dart pub global activate dox
dox create blog
cd blog
dart pub get
```

If the shell does not find `dox`, see [Installation](../getting-started/installation.md#install-the-cli).

The package name is blog, so each import in this tutorial starts with `package:blog/`. The project has a `.env` file with a new app key, and it uses SQLite.

## 2. Start the server

Start the dev server:

```bash
dox s
```

A saved change in `lib/` goes live with no restart. The first start is slower. At the end you see this log line:

```text
[server] Server started at http://[::]:3000 with 8 isolate (DoxHttpServer)
```

The number of isolates is the number of CPU cores on your machine, so your number can be different.

## Check it

Call the ping route from a second terminal:

```bash
curl -i http://localhost:3000/api/ping
```

You see:

```text
HTTP/1.1 200 OK
content-type: text/plain; charset=utf-8
...

pong
```

The route is in `lib/routes/api.dart`. Its router has the prefix api, so `/ping` is at `/api/ping`.

## Next steps

- [Step 2: Model and migration](02-model-and-migration.md): make the posts table and its model.
