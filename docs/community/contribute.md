---
icon: lucide/git-pull-request-arrow
---

# Contribute

Set up the repo, run the tests and send a change to Dox.

To send a change, fork the repo and open a pull request. You need Dart 3.13 or newer.

## Setting up local development

### 1. Clone the repo

Clone the repo:

```bash
git clone git@github.com:dartondox/dox.git
```

### 2. Install melos

Install melos. It runs the commands for all packages of the [Dart pub workspace](https://dart.dev/tools/pub/workspaces):

```bash
dart pub global activate melos
```

### 3. Run melos bootstrap

This gets the packages at the root and links all local packages:

```bash
melos bs
```

### 4. Run the tests and checks

Run the checks of CI before you open a pull request:

```bash
# Run all tests (not `melos test`, a built-in melos command)
melos run test

# Analyze and check format (same as CI)
melos run analyze
melos run format_check
```

### If the project does not run

If `melos bs` fails or the packages do not resolve, start clean:

1. Remove `pubspec.lock` and `.dart_tool` at the root.
2. Remove any old `pubspec_overrides.yaml` and `pubspec.lock` in `packages/*`.
3. Run `melos bs` again.

## Release {#release-maintainers}

Maintainers: see [RELEASING.md](https://github.com/dartondox/dox/blob/main/RELEASING.md).

## Packages in other repos

Most packages have their own repo. See [Packages and repos](../reference/packages.md) for the full list.

The packages in this repo use them from pub.dev. `dox_core` uses `dox_openapi` and `dox_validation`. The database tests run in dox-orm. CI in this repo tests with their newest code: it runs `ci/clone-siblings.sh`, then `ci/use-siblings.sh`.

To work on one of them and Dox together:

1. Clone the repos next to the Dox repo, like `../dox-orm`. `ci/clone-siblings.sh` clones `dox-orm`, `dox-auth`, `dox-openapi`, `dox-validation`, `dox-socketio`, `dox-storage`, `dox-queue`, `dox-scheduler` and `dox-cli`.
   Clone `dox-mailer`, `dox-view` and `dox-inertia` by hand when you need them.
2. Add them to the root `pubspec_overrides.yaml` of the Dox repo. Git ignores this file. For `dox_openapi` and `dox_validation`, `ci/use-siblings.sh` writes it for you.

    ```yaml
    dependency_overrides:
      dox_openapi:
        path: ../dox-openapi
      dox_validation:
        path: ../dox-validation
    ```

3. Run `dart pub get`.

The apps in `examples/` use these clones, so clone them before you run an example. In the other repo, a `pubspec_overrides.yaml` that points to `../dox/packages/...` uses your local Dox packages.

## The HTTP server

The default server, `dox_http_server`, is in this repo, in `packages/dox-http-server`. It is Dart code, so you do not need Rust or a C compiler to change it.

Its TLS and gzip library (`libdox_tls`) is in `packages/dox-io` and comes ready-built. To build the library yourself, run `tool/build_tls.sh` in that package, or `tool/build_tls.ps1` on Windows. The build hook then uses your build from `build/tls/`.

The server and the HTTP client share code in 2 packages of this repo. `packages/dox-convert` has the JSON and UTF-8 code. `packages/dox-io` has the socket code, the TLS code and the HTTP/2 header compression.

The HTTP client, `dox_http_client`, is in `packages/dox-http-client`. It is Dart code too. Its library (`libdox_client`) decodes compressed bodies. For TLS, it uses `libdox_tls`, like the server. To build the library yourself, run `tool/build_native.sh` in the package, or `tool/build_native.ps1` on Windows. The build hook then uses your build from `build/native/`.

To run the tests of `dox_core` on the native server, set `DOX_TEST_SERVER=native`. For the `dart:io` server, set `DOX_TEST_SERVER=io`.

## The native server and the database drivers

These packages live in their own repos:

| Package | Repo | Code |
| --- | --- | --- |
| `dox_http_native` | [dartondox/dox-http-native](https://github.com/dartondox/dox-http-native) | Rust and Dart |
| `dox_postgres_native` | [dartondox/dox-postgres-native](https://github.com/dartondox/dox-postgres-native) | Dart |
| `dox_mysql_native` | [dartondox/dox-mysql-native](https://github.com/dartondox/dox-mysql-native) | Dart |

Dox uses them from pub.dev. The build hook of `dox_http_native` downloads a ready-built library, so you do not need Rust to work on Dox.

The database drivers are Dart code on the sockets of `dox_io`. The code of their shared pool is in this repo, in `packages/dox-io` (`lib/pool.dart`, tests in `test/pool/`). Run the tests of a driver with `dart test --concurrency=1`. Its `CONTRIBUTING.md` shows the database that the tests need.

To work on one of these packages and Dox together:

1. Clone the package next to the Dox repo, like `../dox-http-native`.
2. Add it to the root `pubspec_overrides.yaml` of the Dox repo. Git ignores this file.

    ```yaml
    dependency_overrides:
      dox_http_native:
        path: ../dox-http-native
    ```

3. Run `dart pub get`.

The Rust code of `dox_http_native` is in its `native` folder. Build and test it there. The build hook then uses your build:

```bash
cd dox-http-native/native
cargo build --release
cargo test
cd .. && dart test --concurrency=1
```

## Docs

The docs site is https://dartondox.dev. It is built with MkDocs Material and [mike](https://github.com/jimporter/mike), which keeps one folder per version on the `gh-pages` branch.

| URL | What it is |
| --- | --- |
| `/<version>/...` | the docs of one version, built from `main` |
| `/latest/...` | a copy of the newest version |
| `/` | redirects to `/latest/` |
| old links like `/the-basic/routing/` | redirect to `/latest/the-basic/routing/` |

### Write and preview

Install the tools, then start the preview or run the build:

```bash
python3 -m venv .venv
.venv/bin/pip install -r requirements-docs.txt
.venv/bin/mkdocs serve           # live preview of this branch
.venv/bin/mkdocs build --strict  # the same build as CI. Broken links fail.
```

The build hook `hooks/docs_hooks.py` writes `llms.txt` and `llms-full.txt`. Each pull request that changes the docs runs the Docs check workflow, with three checks:

- `mkdocs build --strict`
- a spell check: `codespell docs --skip "*.svg,*.png,*.ico,*.css,*.js" --ignore-words .codespell-ignore`
- `ci/check-no-tabs.sh`: the docs must not use content tabs

### Deploy

- The docs deploy with each release. The `Docs` workflow (`.github/workflows/docs.yaml`) runs on a `dox_core-v<version>` tag, the same tag that publishes `dox_core`, and runs `mike deploy`. So docs for a feature that is not released yet stay off the site.
- To deploy the docs only, push a `docs-v<version>` tag on `main`. It publishes no package and runs no tests.
- After each deploy, the workflow writes the redirect pages, the root `index.html`, a `404.html` and the `CNAME` file.
- The workflow pushes with the built-in `GITHUB_TOKEN`, so `gh-pages` must not be a protected branch.

## Next steps

- [Status and roadmap](../concepts/status-and-roadmap.md): the state of each package.
- [Showcase](showcase.md): apps built with Dox.
