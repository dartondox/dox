---
icon: lucide/bug
---

# Troubleshooting

Known problems, with the text you see, the cause and the fix.

## The native HTTP library did not load

Symptom: With `DOX_SERVER=native`, the app stops at start with this error. With the default server, the error comes at the first encrypted cookie:

```
Unsupported operation: dox_http_native did not load: <reason>.
Fix: install Rust (cargo, see https://rustup.rs), then run the app again ...
```

At build time (`dart pub get`, `dox serve` or `dox build`) you may also see one of these:

```
dox_http_native: no native library for <os>-<arch>. Install Rust
  (cargo) to build it from source.
dox_http_native: download dox_http_native-<os>-<arch>.<ext>: 404
dox_http_native: download dox_http_native-<os>-<arch>.<ext> failed:
  <error>
dox_http_native: sha256 of dox_http_native-<os>-<arch>.<ext> does not match
dox_http_native: cargo build failed
```

Each message is one line. The lines are broken here to fit the page.

Cause: The package could not find, download or build its native library. Common reasons:

- There was no internet during `dart pub get`, or there is no ready build for your OS and CPU. Ready builds exist for macOS arm64 and x64, Linux x64 and arm64, and Windows x64.
- Rust is not installed, so the library can not be built from source.
- You compiled with `dart compile exe`. It does not run build hooks, so the binary has no native library.
- The reason is `native library ABI <x>, expected <y>`: the library on disk is from another version of the package.

Fix: Pick one:

1. Install Rust with [rustup](https://rustup.rs) and run `dart pub get` again. Dox then builds the library with `cargo`.
2. If the reason is an ABI mismatch and you set `lib_path`, rebuild that library: run `cargo build --release` in the `native` folder of the `dox-http-native` repo.
3. Download the library yourself from the [GitHub releases](https://github.com/dartondox/dox-http-native/releases), and point to it in the root `pubspec.yaml`:

    ```yaml
    hooks:
      user_defines:
        dox_http_native:
          lib_path: /path/to/libdox_http_native.so
    ```

4. Build with `dox build`, not with `dart compile exe`.

See [Native server](../digging-deeper/native-server.md#where-the-library-comes-from).

## A native database driver did not load

Symptom: The app stops when it opens the database, with one of these errors:

```
dox_postgres_native did not load: <reason>.
dox_mysql_native did not load: <reason>.
```

Cause: The driver could not find, download or build its native library. The reasons are the same as for the native HTTP library.

Fix: Use the fixes of [The native HTTP library did not load](#the-native-http-library-did-not-load), with the `dox-postgres-native` or `dox-mysql-native` repo.

See [Postgres native](../database/postgres-native.md) and [MySQL native](../database/mysql-native.md).

## Port already in use

Symptom: At start:

```
SocketException: dox_http_server: bind failed (OS Error: errno = <errno>), port = 3000
```

The `errno` is `48` on macOS and `98` on Linux. With `DOX_SERVER=native`, the text starts with `SocketException: dox_http_native: bind failed`.

Cause: Another process listens on the port, like an old `bin/server.dart` or a second copy of the app.

Fix: Find and stop the process, or use another port:

```bash
lsof -i :3000          # macOS and Linux: who has the port
kill <pid>
```

Or set `APP_PORT=3001` in `.env`.

## The TLS library is not there

Symptom: An app with `AppConfig.tls` stops at start with this error:

```
TlsException: dox_io: no TLS library (libdox_tls.so). Build it with
  tool/build_tls.sh of dox_io, or set the lib_path user define of dox_io
  in the root pubspec.yaml.
```

The error is one line. The line is broken here to fit the page.

Cause: The default server uses the library `libdox_tls` for TLS. The build hook did not get it. Common reasons:

- The build computer has no access to GitHub.
- There is no ready-built library for your OS and CPU.
- You compiled with `dart compile exe`. It does not run build hooks.

Fix: Do one of these:

1. Build with `dox build` on a computer that has access to GitHub.
2. Set `lib_path` in the root `pubspec.yaml`. See [Building with no access to GitHub](../digging-deeper/http-server.md#set-the-path-of-the-library).

## A health check gets 400

Symptom: A health check or a script gets 400, and your code does not run.

Cause: The default server refuses an HTTP/1.1 request with no `Host` header. It also refuses a `Host` with incorrect characters, a path with `\`, and a `CONNECT` request.

Fix: Add a `Host` header to the request. See [HTTP server](../digging-deeper/http-server.md#limits).

## `dart pub upgrade` keeps the old `dox_core`

Symptom: `dart pub upgrade` does not get the newest `dox_core`.

Cause: The `pubspec.yaml` of your app has a `dox_http_server` line with an old version. The newest `dox_core` needs a newer `dox_http_server`.

Fix: Remove the line. `dox_core` brings the package. Then run `dart pub upgrade` again.

## build_runner: conflicting outputs

Symptom: `dox build_runner:build`, `dox serve` or `dox build` stops with a build_runner message that starts with `Conflicting outputs were detected`, and names files like `lib/generated/dtos.g.dart` or `lib/app/models/user/user.model.g.dart`.

Cause: The generated `.g.dart` files are on disk, but `.dart_tool/build` does not know them. This happens after a `git clone` with committed `.g.dart` files, after deleting `.dart_tool`, or after a Dart SDK update.

Fix: Delete the build cache and build again:

```bash
rm -rf .dart_tool/build
dart run build_runner build
```

If that is not enough, delete the `.g.dart` files that the message names, and build again.

## Ambiguous import: `Uuid`, `Name` or `Schema`

Symptom: The analyzer or the build says a name like `Uuid`, `Name`, `Range`, `Image` or `Schema` is an "ambiguous import".

Cause: `dox_core` exports the validation rules (`Uuid`, `Name`, `Range`, `Image`, ...) and the `Schema` class. Another import has a class with the same name, like `package:uuid`. `dox_orm` also has a `Schema` class.

Fix: Hide the name you do not use in that file:

```dart
import 'package:dox_core/dox_core.dart' hide Uuid;
import 'package:dox_orm/dox_orm.dart' hide Schema;
```

## A `.env` value with `#`

A `#` after a space starts a comment. The comment is not part of the value.

```ini
APP_PORT=3000 # dev port   -> 3000
DB_PASSWORD=abc#123        -> abc#123 (no space before the #)
DB_PASSWORD="abc # 123"    -> abc # 123 (quotes keep the #)
```

When a value must have ` #` in it (a space, then `#`), put the value in quotes. The quotes are removed.

## `Hash.make` throws on a long password

Symptom: Saving a user, or registering, gives a 500 answer. The log shows:

```
Invalid argument(s) (password): The password is too long. bcrypt takes
  at most 72 bytes.
```

Cause: `Hash.make()` and `Hash.makeAsync()` use bcrypt, which takes at most 72 bytes. So Dox throws an `ArgumentError` for a longer password.

Fix: Refuse long passwords in your DTO, before you hash them:

```dart
@MaxLength(72)
final String password;
```

`@MaxLength` counts characters, not bytes, so a password with non-ASCII characters can still be over 72 bytes. See [Hashing](../security/hashing.md).

## MySQL 8 login fails

Symptom: The connection to MySQL 8 is refused at login, while the same user works from the `mysql` client. Often the user was made with the default `caching_sha2_password` plugin.

Cause: `caching_sha2_password` needs either TLS or the server RSA public key to send the password. A client that has neither can not log in.

Fix: The Dox MySQL driver supports this plugin. Check these settings of the connection in `lib/config/database.dart`:

| Setting | What to do |
| --- | --- |
| Remote host without TLS | Turn on `useSSL: true`. |
| `useSSL: true` | The server must have TLS on. |
| `host`, `port`, `user`, `password` | A wrong value gives the same login error. `DB_PORT` is `3306` by default for MySQL. |

As a last resort, change the user on the server:

```sql
ALTER USER 'app'@'%' IDENTIFIED WITH mysql_native_password BY 'secret';
```

## SQLite: the database file

Symptom: An `SqliteException` with `unable to open database file`, or an empty database after `dox build`.

Cause: A relative path starts from the folder where you start the app. After `dox build` you run the app from `build/bundle`, where the database is a new empty file. Also, SQLite makes a missing file, but not a missing folder.

Fix:

- Use an absolute path, or make the folder first.
- Set it with `DB_NAME`, like `DB_NAME=/var/lib/my_app/dox.sqlite`.
- Migrations read `DB_DATABASE` or `DB_NAME` as the path too, so use the same value.
- Do not use `:memory:` with more than one isolate. Each isolate gets its own empty database.

## `dox: command not found` after `dart pub global activate`

Symptom:

```
zsh: command not found: dox
```

right after `dart pub global activate dox`.

Cause: The `dox` script is in `$HOME/.pub-cache/bin`, and that folder is not in your path.

Fix: Add it to your shell profile and open a new terminal:

```bash
export PATH="$PATH":"$HOME/.pub-cache/bin"
```

On Windows the folder is `%LOCALAPPDATA%\Pub\Cache\bin`.

## Next steps

- [Error index](errors.md): each message that Dox shows or throws.
- [Production checklist](production-checklist.md): what to check before you deploy.
