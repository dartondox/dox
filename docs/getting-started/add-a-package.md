---
icon: material/package-variant-plus
---

# Add a package

`dox add` adds a Dox package to your app and sets it up.

## Adding a package

Give the short name of the package. The full name, like `dox_orm`, also works:

```bash
dox add orm
```

The command adds the package, writes its config files and adds its keys to `.env`. At the end it shows the next steps.

A package with no setup command is only added to `pubspec.yaml`.

## Options

Words after the name go to the setup command, for example to pick a driver:

```bash
dox add orm --driver=postgres
```

Add `--dev` to add the package as a dev dependency.

## Running it again

You can run `dox add` again. It adds only what is missing, and it never overwrites a file or a `.env` key.

## Packages with a setup command

| Command | What it sets up |
| --- | --- |
| `dox add orm [--driver=sqlite\|postgres\|mysql]` | The ORM and migrations. See [Database](../database/index.md). |
| `dox add queue [--driver=database\|redis\|sync]` | Queued jobs and `bin/queue.dart`. The default is database, and it needs `dox add orm` first. See [Queue](../digging-deeper/queue.md). |
| `dox add scheduler` | Scheduled tasks and `bin/schedule.dart`. See [Scheduler](../digging-deeper/scheduler.md). |
| `dox add mailer [--transport=log\|smtp\|resend\|mailgun\|postmark\|cloudflare\|ses]` | Mail. The default is log. See [Mail](../digging-deeper/mail.md). |
| `dox add cache [--store=file\|redis\|memory\|database]` | Cache stores. The database store needs `dox add orm` first. See [Cache](../digging-deeper/cache.md). |
| `dox add auth` | Access token auth. Needs `dox add orm` and a `User` model first. See [Authentication](../security/authentication.md). |
| `dox add storage [--disk=local\|s3\|azure]` | File storage. See [File storage](../digging-deeper/file-storage.md). |
| `dox add socketio [--broadcasting]` | Socket.IO, and broadcasting with the flag. See [Socket.IO](../packages/socketio.md). |
| `dox add view` | Views and `resources/views/`. See [Views](../the-basic/views.md). |
| `dox add inertia` | The server side of Inertia. It prints the Vite steps. See [Inertia](../the-basic/inertia.md). |
| `dox add mcp` | An MCP server with a sample tool. See [MCP](../packages/mcp.md). |
| `dox add grpc` | gRPC: a sample `.proto` file, a router with the health service and `APP_HTTP2` in `.env`. See [gRPC](../digging-deeper/grpc.md). |
| `dox add graphql [--no-orm]` | A GraphQL API. See [GraphQL](../packages/graphql.md). |
| `dox add telescope` | The debug dashboard. Needs `dox add orm` first. See [Telescope](../packages/telescope.md). |
| `dox add pulse` | The queue dashboard. Needs `dox add orm` and `dox add queue` first. See [Pulse](../packages/pulse.md). |
| `dox add audit` | The security audit of your code. See [Audit](../packages/audit.md). |

The first `dox add orm` can take longer, because the build downloads the SQLite library.

## Next steps

- [Package commands](../digging-deeper/package-commands.md#ship-an-install-command): add a setup command to your own package.
- [CLI](../reference/cli.md): all commands of the CLI.
