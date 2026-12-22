---
icon: lucide/clipboard-check
---

# Audit

`dox audit` finds security problems in your app before you deploy it.

The command reads your routes, your models and the code in `lib/`. The same code always gives the same result, so you can use it in CI.

## Setup

Add the package:

```bash
dox add audit
```

This command also writes the config file `lib/config/audit.dart`.

## Run the audit

Run the builder first, then the audit:

```bash
dox build_runner:build
dox audit
```

Each finding shows the file, the line, the rule and how to correct the problem:

```text
lib/config/cors.dart:5  [cors-origin] CORS allows every origin ('*').
  Fix: List your sites: origin: <String>['https://my.app'].

1 problem found.
```

If the audit finds nothing, it shows `No problems found.` This result does not prove that the app is safe. See [What the audit does not find](#what-the-audit-does-not-find).

## Rules

| Rule | What it finds |
| --- | --- |
| [`write-auth`](#write-auth) | A POST, PUT, PATCH or DELETE route with no auth middleware. |
| [`hidden-secret`](#hidden-secret) | A secret field, like a password, that is in the JSON of a model. |
| [`body-validation`](#body-validation) | A controller method of a write route that reads input with no validation. |
| [`raw-sql`](#raw-sql) | SQL that has a value in its text. |
| [`cors-origin`](#cors-origin) | A CORS config that allows every origin. |

### write-auth

This rule finds a POST, PUT, PATCH or DELETE route that everyone can call:

```dart
Route.post('/posts', (PostController c) => c.store);
```

Add an auth middleware to the route, to its group or to its router:

```dart
Route.post('/posts', <dynamic>[
  AuthMiddleware(),
  (PostController c) => c.store,
]);
```

The rule accepts `AuthMiddleware`, `Can`, `HasRole` and `ValidateSignature`. It also accepts your classes that implement `IAuthMiddleware` or extend one of these classes.

`AuthMiddleware(optional: true)` lets guests through. Thus a write route with only this middleware also gets a finding.

If a route is public, like a login route, [ignore the route](#ignore-a-route).

### hidden-secret

This rule finds a text field with the name of a secret that the model does not hide:

```dart
@DoxModel()
class User extends UserGenerator {
  @Column()
  String? password;
}
```

Add the column name to `hidden`:

```dart
@DoxModel()
class User extends UserGenerator {
  @override
  List<String> get hidden => <String>['password'];

  @Column()
  String? password;
}
```

The rule looks for these words in the name of the field or of the column:

- password, passwd, pwd, passcode and passphrase
- secret, token, otp and credential
- recovery code
- api key, private key, access key, encryption key and signing key

A name that only describes a secret, like `token_type` or `token_expires_at`, gets no finding.

### body-validation

This rule finds a controller method of a write route that reads the input, but does not validate it:

```dart
Future<Post> store(DoxRequest req) async {
  Post post = Post()..title = req.input('title');
  await post.save();
  return post;
}
```

Use a [DTO](../the-basic/dto.md) as a parameter:

```dart
Future<Post> store(SavePost body) async {
  Post post = Post()..title = body.title;
  await post.save();
  return post;
}
```

A call of `req.validate()` in the method is also sufficient:

```dart
SavePost body = await req.validate<SavePost>();
```

### raw-sql

This rule finds SQL that has a value in its text. An attacker can then change the SQL:

```dart
Post().whereRaw('title = $title');
```

Write `@name` in the SQL, and give the value in a map:

```dart
Post().whereRaw('title = @title', <String, dynamic>{'title': title});
```

The rule reads the SQL of `rawQuery`, `whereRaw`, `selectRaw`, `orderByRaw`, `groupByRaw`, `havingRaw` and the raw joins. It also reads `query`, `queryRows`, `execute`, `stream` and `streamRows`.

A name of a column or a table can not be a binding. For such a name, use only names from a fixed list in your code.

### cors-origin

This rule finds a `CORSConfig` that allows every origin:

```dart
CORSConfig cors = CORSConfig(enabled: true, origin: '*');
```

List your sites:

```dart
CORSConfig cors = CORSConfig(
  enabled: true,
  origin: <String>['https://my.app'],
);
```

A config with `enabled: false` gets no finding.

## Ignore a finding

Some findings are correct for your app. For example, a login route must be public.

### Ignore a route

Add an `AuditIgnore` with the rule and the route to the config. Write the route as `dox route:list` shows it:

```dart title="lib/config/audit.dart"
import 'package:dox_audit/dox_audit.dart';

const AuditConfig auditConfig = AuditConfig(
  ignore: <AuditIgnore>[
    AuditIgnore(rule: 'write-auth', route: 'POST /api/login'),
  ],
);
```

### Ignore a line

Put a comment with the rule on the line above the code:

```dart
// dox-audit: ignore raw-sql
query.orderByRaw('$column desc');
```

The comment can also be at the end of the line. If a call has many lines, put the comment at the line with the method name, like `.orderByRaw(`.

A comment on a controller method does not ignore `write-auth`, because one method can have many routes. Use `ignore` in the config. For `AuthMiddleware(optional: true)`, put the comment above the `Route` call.

### Turn off a rule

`disabled` lists the rules that do not run:

```dart title="lib/config/audit.dart"
const AuditConfig auditConfig = AuditConfig(
  disabled: <String>['cors-origin'],
);
```

The audit stops with an error if the config has a rule name that does not exist.

## Your own auth middleware

A class that implements `IAuthMiddleware` needs no config. For other middleware that refuse a request with no user, add the names to `authMiddleware`:

```dart title="lib/config/audit.dart"
const AuditConfig auditConfig = AuditConfig(
  authMiddleware: <String>['ApiKeyMiddleware'],
);
```

## Use it in CI

Run the builder before the audit, as on your computer:

```bash
dox build_runner:build
dox audit
```

The exit code tells the CI job the result:

| Exit code | Meaning |
| --- | --- |
| 0 | The audit found no problems. Routes that it could not check do not change the exit code. See [JSON output](#json-output). |
| 1 | The audit found problems. |
| 2 | The audit did not run. For example, the app does not compile, or the generated files are older than the code. |

### JSON output

`--json` prints the result as JSON, for a script:

```bash
dox audit --json
```

```json
{
  "findings": [
    {
      "rule": "cors-origin",
      "message": "CORS allows every origin ('*').",
      "fix": "List your sites: origin: <String>['https://my.app'].",
      "file": "lib/config/cors.dart",
      "line": 5,
      "route": null
    }
  ],
  "unchecked": []
}
```

`route` has a value only for a finding of a route, like `POST /api/posts`. `unchecked` lists the routes that a rule could not check. Check these routes yourself:

- A write route whose controller code the audit did not find.
- Each `Route.mount`.
- `Route.fallback` with `when`.

## Write your own rule

Extend `AuditRule`. The `check` method gets an `AuditApp`, which has the routes, the models and the Dart files:

```dart title="lib/app/audit/admin_path_rule.dart"
import 'package:dox_audit/dox_audit.dart';

class AdminPathRule extends AuditRule {
  @override
  String get id => 'admin-path';

  @override
  Iterable<AuditFinding> check(AuditApp app) sync* {
    for (AuditRoute route in app.routes) {
      if (!route.path.startsWith('/admin')) continue;
      if (route.middleware.contains('HasRole')) continue;
      yield AuditFinding(
        rule: id,
        message: '${route.label} has no role check.',
        fix: 'Add HasRole to the route.',
        file: route.file,
        line: app.lineOf(route),
        route: route.label,
      );
    }
  }
}
```

Add the rule to `rules`. A config with a rule that is not `const` must be `final`:

```dart title="lib/config/audit.dart"
final AuditConfig auditConfig = AuditConfig(
  rules: <AuditRule>[AdminPathRule()],
);
```

Your rules run after the five rules of the package. `ignore`, `disabled` and the comments also work for your rule.

Do not read the clock, the network or the environment in a rule. The same code must always give the same findings.

## What the audit does not find

A result with no problems does not prove that the app is safe. The audit checks five known mistakes, and only in the code that it can read. Review these parts yourself:

| Part | What the audit does not find |
| --- | --- |
| Other folders | Code that is not in `lib/`, like the migrations in `db/`. |
| Routes | A route that a provider adds, because `dox route:list` does not show it. |
| Input | Input that a closure reads, or that a service reads from the request. |
| Input | Input that a method reads after a validation of other input. One validation is sufficient for the full method. |
| SQL | SQL that comes as a whole from a parameter, from a DTO field or from another function. |
| SQL | SQL from a list that another function fills. |
| Auth | `AuthMiddleware(optional: true)` on a group or a router, or in a variable. The audit finds it only in the `Route` call. |
| Auth | A user who changes the row of another user. The audit does not check who owns a row. |
| CORS | An origin that comes from a variable or from the environment. |
| CORS | `CORSConfig(enabled: false)` with CORS on for one route. |

A route that redirects write methods also gets a `write-auth` finding. Ignore it if the redirect is public.

## Next steps

- [Authentication](../security/authentication.md): protect your routes.
- [DTOs](../the-basic/dto.md): validate the input.
- [Production checklist](../reference/production-checklist.md): more checks before you deploy.
