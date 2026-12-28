# Contributing to Dox

Thank you for helping Dox. The full guide is here:
https://dartondox.dev/latest/community/contribute/
(source: `docs/community/contribute.md`)

## Bugs and feature requests

Use GitHub issues: https://github.com/dartondox/dox/issues

For security problems, see [SECURITY.md](SECURITY.md). Do not open a public issue.

## Pull requests

Send changes as pull requests against `main`. Before you ask for review:

- CI is green.
- `melos run analyze` (`dart analyze --fatal-infos`) has no warnings.
- `melos run format_check` passes.
- Add a changelog entry under `## Unreleased` in the package `CHANGELOG.md`.
- Do not change versions in the PR.

## Tests

Every new feature and every bug fix must add tests.

Run the tests with `melos run test`. CI runs them on every push and pull request.

CI runs the `dox_core` tests on the default server (`dox_http_server`) only. A change to code that is specific to a different server is not tested in CI. For such a change, run the `dox_core` tests on that server on your computer:

```bash
cd packages/dox-core
DOX_TEST_SERVER=io dart test --concurrency=1      # plain dart:io
DOX_TEST_SERVER=native dart test --concurrency=1  # dox_http_native
```

## Fuzz tests

A fuzz target gives many changed inputs to a parser of client input. It fails when the parser throws an error that is not a 4xx answer, when the result is wrong, or when the parser does not end. The targets are in `packages/dox-core/fuzz`. One file is one target. They use the [covfuzz](https://pub.dev/packages/covfuzz) package.

Run one target from `packages/dox-core`:

```sh
dart run --enable-vm-service=0 --no-pause-isolates-on-exit fuzz/form_body.dart
```

The run prints its random seed. To run the same inputs again, give the seed as the first argument. The second argument is the time of the coverage part in seconds (default 60).

CI runs all targets for a pull request that changes a parser of client input (the list is in `.github/workflows/fuzz.yml`). Each target runs in its own job, at the same time. When a target fails, the log shows the smallest input that fails. Add that input to the unit tests with the fix.

To add a target, add a file with a class that extends one of these:

- `FuzzTarget`, for a parser that is synchronous. It uses covfuzz, with coverage feedback.
- `AsyncFuzzTarget`, for a parser that reads a stream (see `fuzz/multipart.dart`). covfuzz can only call synchronous code, so this class has its own loop with no coverage feedback.

In `check`, call the parser with the same steps as the server. Then throw an error if the result breaks a rule that must always be true.

### Fuzz tests of dox_http_server

The targets of the pure Dart server are in `packages/dox-http-server/fuzz`. They use the same layout and the same two classes. The package does not use dox_core, thus `fuzz/src` has its own copy of the two classes.

- `headers` and `request_target` extend `FuzzTarget`. They give changed inputs to one parser.
- `http1`, `h2`, `websocket` and `response` extend `AsyncFuzzTarget`. They start a server on a loopback port and send each input on a new connection. Then the client closes its write side, or resets the connection, or waits for the idle timeout of the server.

A live target fails when the server throws an error of its own, when an answer is not valid, or when an input does not end in 5 seconds. A 4xx answer, an HTTP/2 RST_STREAM or GOAWAY, or a closed connection is not a failure. The log shows the input as text and as hex, a smaller input that fails in the same way, and the random seed.

Run one target from `packages/dox-http-server`:

```sh
dart run --enable-vm-service=0 --no-pause-isolates-on-exit fuzz/http1.dart
```

The arguments are the same as for dox_core. To log each new type of failure and then continue, set `FUZZ_KEEP_GOING=1`. CI stops at the first failure.

The packages `dox-convert` and `dox-io` have one target each: `json_encode` and `hpack`. The package `dox-http-client` has two: `answer` and `h2_answer`. They need its native library `libdox_client`. Run `tool/build_native.sh` in that package first.

CI runs the targets of these 4 packages for a pull request that changes their parsers (the list is in `.github/workflows/fuzz-http-server.yml`).

## Code style

Follow the lints in each package's `analysis_options.yaml`.
