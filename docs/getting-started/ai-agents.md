---
icon: material/robot-outline
---

# AI agents

Give your AI coding agent the real Dox API with skills, `AGENTS.md` and the llms files.

Without the real API, an agent guesses class and method names, and the code does not compile. Dox gives two sources:

- **Skills**: short guides that each package ships. The agent reads them while it writes code in your app.
- **llms files**: these docs as plain text, for a chat or a tool with no skills.

## Skills

A skill is a `SKILL.md` file with the real API of one package and the steps for the usual tasks. A skill comes with the package, so it always agrees with the package version of your app.

These packages ship a skill:

| Package | Skill | Use it for |
| --- | --- | --- |
| `dox_core` | `dox-core-guide` | routes, controllers, DTOs, serializers, middleware, providers, env config, CLI commands, HTTP tests |
| `dox_orm` | `dox-orm-guide` | models, queries, relations, pagination, transactions, factories, the switch to Postgres or MySQL |
| `dox_migration` | `dox-migration-guide` | migrations, table changes, seeders |
| `dox_validation` | `dox-validation-guide` | DTO rules, custom rules and messages, fluent schemas, database rules |
| `dox_auth` | `dox-auth-guide` | login and logout, JWT, session and access token guards, gates and policies |
| `dox_permission` | `dox-permission-guide` | roles and permissions in the database, role checks on routes |
| `dox_openapi` | `dox-openapi-guide` | the API docs at `/docs`, annotations for the OpenAPI document |
| `dox_cache` | `dox-cache-guide` | cache stores, `remember`, tags, cache locks, the cache in tests |
| `dox_queue` | `dox-queue-guide` | queue jobs, the worker, the Redis and database drivers, failed jobs, chains and batches |
| `dox_scheduler` | `dox-scheduler-guide` | scheduled tasks, cron frequencies, no double runs on many servers |
| `dox_storage` | `dox-storage-guide` | files and uploads, local, S3, Azure and memory disks, signed URLs |
| `dox_mailer` | `dox-mailer-guide` | mail config, mailables, Markdown mail, queued mail, transports, mail in tests |
| `dox_socketio` | `dox-socketio-guide` | realtime events, rooms, socket login, the Redis adapter, broadcasts |
| `dox_view` | `dox-view-guide` | HTML pages with `.dox.html` templates, layouts, components, forms with CSRF |
| `dox_inertia` | `dox-inertia-guide` | Inertia.js pages with React, Vue or Svelte, shared props, Vite and SSR |
| `dox_mcp` | `dox-mcp-guide` | an MCP server: tools, a route with auth, sessions, OAuth sign-in |
| `dox_telescope` | `dox-telescope-guide`, `dox-telescope-debug` | the setup of the debug dashboard, and how to debug with the recorded requests, queries, errors and traces |
| `dox_grpc` | `dox-grpc-guide` | gRPC services: the `.proto` file, the service class, status codes, deadlines |
| `dox_graphql` | `dox-graphql-guide` | a GraphQL API from annotations and ORM models, auth and limits |
| `ioredis` | `ioredis-guide` | Redis connections, commands, pipelines, transactions, pub/sub |

## Install the skills

The [skills](https://pub.dev/packages/skills) tool copies the skills from your packages into the skills folder of your agent. Run it in the root folder of your app, after `dart pub get`:

```bash
dart run skills@ get
```

It asks which skills to install. Add `--all` to install all of them:

```bash
dart run skills@ get --all
```

### Select your agent

The tool finds your agent from the folders in your project, like `.claude/`. If it finds none, it asks you. To set the agent, use `--agent`:

```bash
dart run skills@ get --all --agent claude
```

| Agent | `--agent` | Skills folder |
| --- | --- | --- |
| Claude Code | `claude` | `.claude/skills/` |
| Codex | `codex` | `.agents/skills/` |
| Cursor | `cursor` | `.cursor/skills/` |
| GitHub Copilot | `copilot` | `.github/skills/` |
| Cline | `cline` | `.cline/skills/` |
| OpenCode | `opencode` | `.opencode/skills/` |
| Antigravity | `antigravity` | `.agents/skills/` |
| Other agents | `generic` | `.agents/skills/` |

The tool does not find GitHub Copilot, so for Copilot always add `--agent copilot`.

### Run it again after a package change

The installed skills are copies. Run the tool again after you add or update a package:

```bash
dart run skills@ get
```

With `--all`, it also removes the skills of packages that you do not use now.

### Get the skill of a package you do not import

The tool reads only `pubspec.yaml`. To get the skill of a package that another package uses, add it to your app:

```bash
dart pub add ioredis
dart run skills@ get
```

### Make sure that it worked

List the installed skills:

```bash
dart run skills@ list
```

For Claude Code, the core skill is `.claude/skills/dox-core-guide/SKILL.md`. If your tool has no skills, give the `SKILL.md` file to the agent.

## AGENTS.md

Most coding agents read the `AGENTS.md` file in the root folder of your app before they change code.

The starter project has one. It tells the agent the folder layout, the `dox` commands and the rules of the project. Edit it when your app gets its own rules.

## dox describe

The skills and `AGENTS.md` do not know your routes and models. `dox describe` prints them as JSON, so the agent does not have to read each file:

```bash
dox describe
```

The JSON has the routes with their requests and responses, the models with their relations, the Dox packages and the migrations.

For all the options, see [`dox describe`](../reference/cli.md#dox-describe).

## Check the code of the agent

An agent can forget an auth middleware or a validation. `dox audit` finds these mistakes. Add the package one time with `dox add audit`.

After the agent changes the code, run the builder and the audit:

```bash
dox build_runner:build
dox audit
```

The command finds five usual security mistakes and says how to correct each one. See [Audit](../packages/audit.md).

## Debug with the agent

Telescope records the requests, queries, errors and jobs of your app. The agent can read them as JSON, so it sees what the app did. Add the package one time with `dox add telescope`.

List the last errors, then read one with its trace:

```bash
dox telescope:list exceptions --limit=5
dox telescope:show <id>
```

After the agent corrects the bug, send the recorded request again:

```bash
dox replay <id>
```

The command prints the recorded status and the new status. See [Telescope](../packages/telescope.md#reading-entries-from-the-command-line).

## Make a feature from a spec

Let the agent write a short spec file, not each file of the feature. `dox make:feature` then writes the models, migrations, DTOs, controllers, routes and tests:

```bash
dox make:feature specs/orders.yaml
```

The same spec always gives the same code. See [Generate a feature](../digging-deeper/make-feature.md).

## llms.txt and llms-full.txt

For a chat or a tool with no skills, the docs site has two plain text files in the [llms.txt](https://llmstxt.org) format:

| File | What it holds |
| --- | --- |
| [llms.txt](https://dartondox.dev/llms.txt) | A short description of Dox, then one line for each page with its title and its link. |
| [llms-full.txt](https://dartondox.dev/llms-full.txt) | All the docs as one Markdown file, in the order of the menu. |

### Use them

Give the files to an agent in one of these ways:

1. Paste the link `https://dartondox.dev/llms-full.txt` in a chat agent that can open links.
2. Add the link as a docs source in your editor.
3. Download the file, then attach it to the chat:

    ```bash
    curl -o dox-docs.md https://dartondox.dev/llms-full.txt
    ```

If your agent cannot hold the large file, give it `llms.txt`. The agent then opens only the pages that it needs.

## Next steps

- [Installation](installation.md): create a project.
- [Audit](../packages/audit.md): the rules of `dox audit`.
- [Telescope](../packages/telescope.md): the debug dashboard and its commands.
- [MCP server](../packages/mcp.md): give AI clients tools from your own app.
