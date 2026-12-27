---
icon: lucide/user-lock
---

# Authentication

`dox_auth` lets users register, log in and log out, and it protects routes so only logged in users can use them.

There are three ways to keep a user logged in: access tokens, JWT and sessions. This page uses access tokens. Your app builds password reset and two-step login itself. For rules about what a user may do, see [Authorization](authorization.md).

## Setup

These steps start from a new app made with `dox create my_app`. It has a `User` model and a `users` table.

### Choosing a guard

A **guard** is a named way to log in, like `api` or `web`. It has a driver (how the login is kept) and a provider (which model holds the users):

| Your app | Use |
| --- | --- |
| An API for a mobile app, a front end on another domain, or scripts | [Access tokens](#access-tokens). You can revoke each token, give it abilities and renew it. |
| An API where other services check the token with a key | [JWT tokens](jwt.md). The token is signed, so there is no token table. |
| Web pages served by this app (forms, Inertia) | [Session login](session-login.md). The browser sends the session cookie. |
| Web pages and an API in one app | [More than one guard](#more-than-one-guard). |

If you are not sure, use access tokens for an API.

### Installing

Run the command, then the migration that it writes:

```bash
dox add auth
dox migrate
```

The command writes the auth config, the provider and the [token table](#creating-the-token-table) migration. It needs the ORM and a `User` model in `lib/app/models/user/user.model.dart`. If your model is in another file, run `dart pub add dox_auth` and write the config and the provider below yourself.

### The user model

Put the password in `hidden`, so `toJson()` leaves it out. The model of a new app already does this:

```dart title="lib/app/models/user/user.model.dart"
@override
List<String> get hidden => <String>['password'];
```

### Configuration {#4-add-the-auth-config}

The config lists the guards. This config has one guard, `api`, with access tokens:

```dart title="lib/config/auth.dart"
import 'package:dox_auth/dox_auth.dart';
import 'package:my_app/app/models/user/user.model.dart';

AuthConfig authConfig = AuthConfig(
  defaultGuard: 'api',
  guards: <String, AuthGuard>{
    'api': AuthGuard(
      driver: AccessTokenAuthDriver(expiresIn: const Duration(days: 30)),
      provider: AuthProvider(model: () => User()),
    ),
  },
);
```

`Auth()` and `AuthMiddleware()` use the `defaultGuard`.

| Option | Default | What it does |
| --- | --- | --- |
| `AuthConfig(defaultGuard:)` | required | the guard to use when no guard is given |
| `AuthConfig(guards:)` | `{}` | the guards, by name |
| `AuthConfig(flags:)` | all off | opt-in behavior. See [Flags](#flags) |
| `AuthGuard(driver:)` | required | `AccessTokenAuthDriver`, `JwtAuthDriver`, `SessionAuthDriver`, or your own `AuthDriver` |
| `AuthGuard(provider:)` | required | the `AuthProvider` |
| `AuthProvider(model:)` | required | a function that makes a new model, like `() => User()` |
| `AuthProvider(identifierFields:)` | `['email']` | the fields that `attempt` searches by |
| `AuthProvider(passwordField:)` | `'password'` | the column with the bcrypt hash |

### Flags

Turn on opt-in behavior with `flags`. All flags are off by default:

```dart title="lib/config/auth.dart"
AuthConfig authConfig = AuthConfig(
  defaultGuard: 'api',
  guards: guards,
  flags: const AuthFlags(jsonNoRedirect: true),
);
```

| Flag | What it does |
| --- | --- |
| `forbidGuest` | A guest gets 403, not 401, from a gate check. See [Authorization](authorization.md#auth-flags). |
| `jsonNoRedirect` | A JSON client gets 401, not a redirect. See [Redirecting guests](#redirecting-guests). |
| `endSessionsOnPasswordChange` | A password change ends the sessions of the user. See [Session login](session-login.md#end-other-sessions-when-the-password-changes). |

`AuthFlags.all()` turns on every flag.

### Loading the config {#5-load-the-config-when-the-app-starts}

A `DoxProvider` gives the config to `dox_auth` when the app starts:

```dart title="lib/providers/auth_provider.dart"
import 'package:dox_auth/dox_auth.dart';
import 'package:dox_core/dox_core.dart';
import 'package:my_app/config/auth.dart';

class AppAuthProvider extends DoxProvider {
  @override
  void setup() {
    Auth.initialize(authConfig);
  }
}
```

### Validating the input {#3-add-the-input-checks}

Check the register and login body with [DTOs](../the-basic/validation.md). Bad input gets 422:

```dart title="lib/app/dtos/auth/auth.dto.dart"
import 'package:dox_core/dox_core.dart';
import 'package:dox_orm/dox_orm.dart' hide Schema;

part 'auth.dto.g.dart';

/// The body of a register request.
@Dto()
class RegisterUser {
  @Trim()
  @Length(min: 1, max: 255)
  final String name;

  @Trim()
  @Lowercase()
  @Email()
  @Unique('users', column: 'email')
  final String email;

  /// bcrypt reads at most 72 bytes
  @Length(min: 8, max: 72)
  final String password;

  const RegisterUser({
    required this.name,
    required this.email,
    required this.password,
  });

  static const DtoSchema<RegisterUser> schema = $RegisterUserDto;
}

/// The body of a login request.
@Dto()
class LoginUser {
  @Trim()
  @Lowercase()
  @Email()
  final String email;

  final String password;

  const LoginUser({required this.email, required this.password});

  static const DtoSchema<LoginUser> schema = $LoginUserDto;
}
```

Then run the code generator:

```bash
dart run build_runner build
```

## Access tokens

An **access token** is an API token that you can revoke at any time. The table keeps only a SHA-256 hash of the token, so you see the plain token only one time, when you make it.

The [setup](#setup) added the `api` guard with `AccessTokenAuthDriver`. Its options:

| Option | Default | What it does |
| --- | --- | --- |
| `table` | `'auth_access_tokens'` | the table of the tokens |
| `connection` | the default connection | the `dox_orm` connection name. Make the table on this connection |
| `expiresIn` | none | how long a new token works |
| `hashRounds` | 10 | the bcrypt cost of your stored hashes. See [Password hash cost](#password-hash-cost) |
| `type` | the guard name | a token works only on a guard with the same type. If you rename a guard, set the old name here |
| `stringIds` | false | true for users with text ids |
| `uuidIds` | false | true for users with uuid ids |
| `throwOnError` | false | true throws a database error in a token check. See [When the database fails](#when-the-database-fails) |

### Creating the token table

`dox add auth` wrote the migration. To write it yourself, run:

```bash
dox auth:tokens-table --users-table=users
dox migrate
```

`--users-table=users` adds a foreign key with cascade delete, so a deleted user loses its tokens.

!!! warning
    Without `--users-table`, call `revokeAllAccessTokens(user)` when you delete a user. Else old tokens can match a new user with the same id.

The flags set the options of `AccessTokenTables.up` in the migration:

| Option of `AccessTokenTables.up` | Flag | Default | What it does |
| --- | --- | --- | --- |
| `table` | none (edit the migration) | `'auth_access_tokens'` | the table name. Use the same name as the driver `table` |
| `uuidIds` | `--uuid` | false | for users with uuid ids. Also set `uuidIds: true` on the driver |
| `stringIds` | `--string-ids` | false | for users with text ids. Also set `stringIds: true` on the driver. Do not use it with `--uuid` |
| `usersTable` | `--users-table=users` | none | a foreign key to the key of this table, with cascade delete |
| `usersKey` | `--users-key=uid` | `'id'` | the key column of `usersTable` |

`AccessTokenTables.down(schema)` drops the table.

### Issuing tokens

The controller makes a token on register and on login:

```dart title="lib/app/http/controllers/auth.controller.dart"
import 'package:dox_auth/dox_auth.dart';
import 'package:dox_core/dox_core.dart';
import 'package:my_app/app/dtos/auth/auth.dto.dart';
import 'package:my_app/app/models/user/user.model.dart';

@Inject()
class AuthController {
  /// POST /api/auth/register: make an account and give a token.
  Future<DoxResponse> register(RegisterUser body) async {
    User user = User()
      ..name = body.name
      ..email = body.email
      ..password = await Hash.makeAsync(body.password);
    await user.save();

    AccessToken token = await Auth().createAccessToken(user, name: 'login');
    return response(<String, dynamic>{
      'token': token.value,
      'user': user,
    }).statusCode(201);
  }

  /// POST /api/auth/login: check the email and password, give a token.
  Future<Map<String, dynamic>> login(DoxRequest req, LoginUser body) async {
    Auth auth = Auth(ip: req.ip());
    String? token = await auth.attempt(<String, dynamic>{
      'email': body.email,
      'password': body.password,
    });
    if (token == null) {
      throw UnAuthorizedException(message: 'Wrong email or password');
    }
    return <String, dynamic>{'token': token, 'user': auth.user<User>()};
  }

  /// GET /api/auth/me: the logged-in user.
  User? me(DoxRequest req) {
    return req.auth?.user<User>();
  }

  /// POST /api/auth/logout: the token of this request stops working.
  Future<Map<String, bool>> logout(DoxRequest req) async {
    await (req.auth as Auth).revokeToken(req);
    return <String, bool>{'logged_out': true};
  }
}
```

`attempt` gives a new token with all abilities, or null when the email or the password is wrong. `Auth(ip: req.ip())` gives the client ip to the [login throttle](#login-throttle).

### Protecting the API routes

Add `AuthMiddleware()` to a route. A request with no good token gets 401. Also put a [rate limit](rate-limiting.md) on register and login, to slow down password guesses:

```dart title="lib/routes/api.dart"
import 'package:dox_auth/dox_auth.dart';
import 'package:dox_core/dox_core.dart';
import 'package:my_app/app/http/controllers/api.controller.dart';
import 'package:my_app/app/http/controllers/auth.controller.dart';

class ApiRouter extends Router {
  @override
  String get prefix => 'api';

  @override
  List<dynamic> get middleware => <dynamic>[];

  @override
  void register() {
    Route.get('/ping', (ApiController c) => c.pong);

    // for guests
    Route.post('/auth/register', <dynamic>[
      RateLimit(max: 5, name: 'register'),
      (AuthController c) => c.register,
    ]);
    Route.post('/auth/login', <dynamic>[
      RateLimit(max: 5, name: 'login'),
      (AuthController c) => c.login,
    ]);

    // for logged-in users
    Route.get('/auth/me', <dynamic>[
      AuthMiddleware(),
      (AuthController c) => c.me,
    ]);
    Route.post('/auth/logout', <dynamic>[
      AuthMiddleware(),
      (AuthController c) => c.logout,
    ]);
  }
}
```

Run `dart run build_runner build` again, then start the app with `dox s`.

### Sending the token

The client sends the token in the `Authorization` header:

```bash
# log in, and keep the token in TOKEN
curl -X POST localhost:3000/api/auth/login \
  -H 'Content-Type: application/json' \
  -d '{"email":"ada@example.com","password":"secret-pass"}'
# 200 {"token":"oat_2.OTAG...","user":{"id":1,...}}
TOKEN='oat_2.OTAG...'

curl localhost:3000/api/auth/me -H "Authorization: Bearer $TOKEN"
# 200 {"id":1,"name":"Ada","email":"ada@example.com",...}

curl localhost:3000/api/auth/me
# 401 {"code":"unauthorized","message":"Authentication failed"}
```

### Token abilities {#abilities}

An **ability** is a name like `posts:read` on a token. Give the abilities when you make the token. The default is `*`, which means all abilities:

```dart
AccessToken token = await auth.createAccessToken(
  auth.user<User>()!,
  name: 'script',
  abilities: <String>['posts:read'],
  expiresIn: const Duration(days: 90),
);
```

### Checking an ability

`tokenCan` is true when the token of the request has the ability or `*`. It is always false for a session or JWT login:

```dart
if (!(req.auth as Auth).tokenCan('posts:read')) {
  throw ForbiddenHttpException();
}
```

!!! warning
    `AuthMiddleware` only checks that the token is good. Check the ability on each route that needs one. Guard the routes that make or renew tokens with an ability like `tokens:manage`, so a leaked script token can not make new tokens.

### Changing the abilities

Replace all abilities of a token:

```dart
await auth.setAccessTokenAbilities(token, <String>['posts:read']);
```

### Listing tokens

Get all tokens of a user, newest first:

```dart
List<AccessToken> tokens = await Auth().accessTokens(user);
```

### Revoking tokens

A revoked token stops at once:

```dart
await Auth().revokeAccessToken(user, id); // false when no such token
await Auth().revokeAllAccessTokens(user); // all tokens, gives how many
await Auth().revokeToken(req);            // the token of this request
```

### Deleting expired tokens

Expired tokens stay in the table. Delete them from a [scheduled task](../digging-deeper/scheduler.md):

```dart
int deleted = await Auth().pruneExpiredAccessTokens();
```

### The token object

`currentAccessToken` gives the `AccessToken` of the request. `token.toJson()` has no hash and no plain token, so you can send a token list to the client:

```dart
AccessToken? token = (req.auth as Auth).currentAccessToken;
```

| Field | What it is |
| --- | --- |
| `id` | the row id |
| `value` | the plain token. Set only by `createAccessToken` and `rotateAccessToken` |
| `name`, `type` | the name and the type |
| `tokenableType`, `tokenableId` | the table name and the id of the user |
| `abilities` | the list of abilities |
| `lastUsedAt`, `expiresAt`, `createdAt`, `updatedAt` | times, in UTC |
| `user` | the user. Null in the list of `accessTokens(user)` |
| `can(ability)`, `cannot(ability)` | check one ability |

### Rotating tokens {#rotate-a-token}

`rotateAccessToken` renews a token before it expires. The new token has the same user, name and abilities, and the old token stops at once:

```dart
/// POST /api/auth/refresh: a new token in place of the token of this
/// request. The old token stops working at once.
Future<Map<String, dynamic>> refresh(DoxRequest req) async {
  Auth auth = req.auth as Auth;
  if (!auth.tokenCan('tokens:manage')) {
    throw ForbiddenHttpException();
  }
  AccessToken next = await auth.rotateAccessToken(auth.currentAccessToken!);
  return <String, dynamic>{
    'token': next.value,
    'expires_at': next.expiresAt?.toIso8601String(),
  };
}
```

A token can be rotated only once, also in the grace time. A second rotate gets 401. Give `name` or `expiresIn` to change them on the new token.

Each rotate gives a full new life, so a client that rotates again and again stays logged in. To set a limit, keep the first login time yourself.

For a client that sends requests in parallel, give a short `grace` time. A stolen old token also works in that time:

```dart
rotateAccessToken(token, grace: const Duration(seconds: 10))
```

### Users with uuid or text ids

The token table keeps the user id as a big integer by default. For other ids, use the same choice in the migration and on the driver:

- uuid ids: `dox auth:tokens-table --uuid` and `AccessTokenAuthDriver(uuidIds: true)`.
- text ids: `dox auth:tokens-table --string-ids` and `AccessTokenAuthDriver(stringIds: true)`.

## JWT tokens

A **JWT** is a signed token with no token table. The JWT guard has its own page:

- [JWT tokens](jwt.md): the guard, its options, and how to issue a token.
- [Revoking tokens](jwt.md#revoking-tokens){#revoke-tokens}
- [Caching the user](jwt.md#caching-the-user){#caching-the-user}
- [Changing the secret](jwt.md#changing-the-secret){#change-the-jwt-secret}

## Session login for web pages

For web pages that this app serves, keep the login in the session. See [Session login](session-login.md).

## Protecting routes

### More than one guard

One app can have many kinds of login, like a session for web pages, tokens for the API, and admins in their own table. Each guard has its own driver and user model:

```dart title="lib/config/auth.dart"
import 'package:dox_auth/dox_auth.dart';
import 'package:my_app/app/models/admin/admin.model.dart';
import 'package:my_app/app/models/user/user.model.dart';

AuthConfig authConfig = AuthConfig(
  defaultGuard: 'web',
  guards: <String, AuthGuard>{
    'web': AuthGuard(
      driver: SessionAuthDriver(),
      provider: AuthProvider(model: () => User()),
    ),
    'api': AuthGuard(
      driver: AccessTokenAuthDriver(),
      provider: AuthProvider(model: () => User()),
    ),
    'admin': AuthGuard(
      driver: AccessTokenAuthDriver(table: 'admin_access_tokens'),
      provider: AuthProvider(model: () => Admin()),
    ),
  },
);
```

Select a guard by name with `guard`:

```dart
String? token = await Auth(guard: 'admin').attempt(credentials);

Route.get('/admin', <dynamic>[
  AuthMiddleware(guard: 'admin'),
  (AdminController c) => c.index,
]);
```

To accept many guards on a route, use `guards`. The first guard with a good login sets `req.auth`:

```dart
Route.get('/me', <dynamic>[
  AuthMiddleware(guards: <String>['web', 'api']),
  (UserController c) => c.me,
]);
```

A token of one guard does not work on another guard. Give each user model its own token table, with `table` on the driver and in the migration: `AccessTokenTables.up(schema, table: 'admin_access_tokens')`.

### Optional login

`AuthMiddleware(optional: true)` sets `req.auth` when the login is good, and lets guests through with `req.auth` as null:

```dart
Route.get('/posts', <dynamic>[
  AuthMiddleware(optional: true),
  (PostController c) => c.index,
]);
```

`AuthMiddleware().asOptional()` gives the same middleware. A database error in a token check then goes on as a guest and is reported. With the session driver, it gives 500.

### Pages for guests only

`GuestMiddleware` sends a logged-in user to `redirectTo`. With no `redirectTo`, the answer is 403. Give `guard` to check another guard:

```dart
Route.get('/login', <dynamic>[
  GuestMiddleware(redirectTo: '/dashboard'),
  (PageController c) => c.login,
]);
```

### Redirecting guests

Send a guest to the login page in place of 401 with `redirectTo`:

```dart
AuthMiddleware(redirectTo: '/login')
```

With the `jsonNoRedirect` [flag](#flags), a JSON client gets 401 and no redirect. A JSON client sends a JSON `Accept` header, a JSON body, or `X-Requested-With: XMLHttpRequest`. An Inertia request still gets the redirect.

### Getting the logged in user

After `AuthMiddleware`, `req.auth` holds the login. It is null for a guest:

```dart
User? user = req.auth?.user<User>();
dynamic id = req.auth?.id();                  // the primary key
bool loggedIn = req.auth?.isLoggedIn() ?? false;
Map<String, dynamic>? json = req.auth?.toJson(); // no hidden fields
```

On `Auth`, `check()` is the same as `isLoggedIn()`, and `guest()` is the opposite. For `tokenCan`, `currentAccessToken` and `revokeToken`, cast it: `req.auth as Auth`.

### Setting the user yourself

In your own middleware, set the user with `setUser`. Then `req.auth` gives this user:

```dart
Auth(guard: 'api').setUser(req, user);
```

## Checking a password

### Logging in with another field

`attempt` searches the user by `identifierFields` and checks the column in `passwordField`. Change them for a username login, or a hash in another column:

```dart
AuthProvider(
  model: () => User(),
  identifierFields: <String>['username'],
  passwordField: 'password_hash',
)
```

### Checking a password only

`once` checks the password like `attempt`, but makes no token and does not touch the session. It gives true or false:

```dart
bool ok = await Auth(ip: req.ip()).once(credentials);
```

### Two-step login

Your app makes and checks the code of a two-step login. For the token part, see [Two-step login](two-step-login.md).

## Login throttle {#login-throttle}

Limit failed logins, to stop password guesses on one account. The throttle is off by default. Turn it on in your auth provider:

```dart title="lib/providers/auth_provider.dart"
import 'package:dox_auth/dox_auth.dart';
import 'package:dox_core/dox_core.dart';
import 'package:my_app/config/auth.dart';

class AppAuthProvider extends DoxProvider {
  @override
  void setup() {
    Auth.initialize(authConfig);
    Auth.throttle = LoginThrottle();
  }
}
```

| Option | Default | What it does |
| --- | --- | --- |
| `maxAttempts` | 5 | failed logins allowed for each login field and ip |
| `decay` | `Duration(minutes: 1)` | how long the count is kept, from the first failed login |
| `store` | the default store | the cache store for the counts |

After `maxAttempts` failed logins for the same email and ip, the next try throws `LoginThrottledException` (429) until `decay` has passed. Its `retryAfter` gives the time to wait. A good login clears the count.

!!! warning
    Always give the ip with `Auth(ip: req.ip())`. Without an ip, the count is for the account only, so anyone can lock an account. `attemptSession` takes the ip from the request.

With many servers, or with the memory store, use a shared store, like `LoginThrottle(store: 'redis')`. The memory store keeps one count for each isolate. The throttle does not stop many tries sent at the same time, so also keep a `RateLimit` on the login route.

### Using the throttle in your own login

To count the failed tries of your own check, like a two-step code, call the throttle yourself. The first value of `key` is a name for the count. Give no ip here, so the count is for the user on every ip:

```dart
LoginThrottle throttle = LoginThrottle(maxAttempts: 3);
String key =
    LoginThrottle.key('two-step', <Object?>[user.email], null);

await throttle.check(key); // throws LoginThrottledException
await throttle.hit(key);   // count one failed try
await throttle.clear(key); // after a good try
```

## Password hash cost {#password-hash-cost}

Passwords use bcrypt with cost 10. If you change [`Hash.rounds`](hashing.md#changing-the-cost), set the same `hashRounds` on the driver, so a login for an unknown email takes as long as a wrong password:

```dart
Hash.rounds = 12;
AccessTokenAuthDriver(hashRounds: 12);
```

### Hashing old passwords again

Old hashes keep their cost and still work. Hash them again on the next good login:

```dart
if (Auth.needsRehash(user.password!)) {
  user.password = await Hash.makeAsync(password);
  await user.save();
  // with a session login and the endSessionsOnPasswordChange flag:
  // Auth().updateSessionPasswordHash(req, user);
}
```

`Auth.needsRehash(hash, rounds: 12)` checks against another cost. `Auth.hashCost(hash)` gives the cost of a hash, or null.

## Checking a login with no request {#check-a-login-with-no-request}

Code with no request, like a [Socket.IO](../packages/socketio.md#log-in-a-socket) login, can check a token or a session. Both give null when the login is not good:

```dart
User? user = await Auth(guard: 'api').userFromToken(token);
User? user = await Auth(guard: 'web').userFromSession(session);
```

`userFromToken` works for JWT and access token guards. Give the token without the `Bearer ` prefix. For `userFromSession`, load the session with `SessionMiddleware().fromCookie(value)`. See [Session](../the-basic/session.md#other-cases).

## Writing your own guard

To log users in your own way, like with an API key in a header, extend `AuthDriver` and return the user from `verifyToken`. This driver finds the user by a SHA-256 hash of the key, with the `crypto` package:

```dart title="lib/app/auth/api_key_auth_driver.dart"
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dox_auth/dox_auth.dart';
import 'package:dox_orm/dox_orm.dart';

/// `Authorization: Bearer <api key>` gives the user with this key.
class ApiKeyAuthDriver extends AuthDriver {
  @override
  Future<Model<dynamic>?> verifyToken(IDoxRequest req, String guard) async {
    String header = req.header('Authorization') ?? '';
    if (!header.startsWith('Bearer ')) return null;
    String key = header.substring(7).trim();
    String hash = sha256.convert(utf8.encode(key)).toString();
    Model<dynamic> model = AuthEngine().guard(guard).provider.model();
    return await model.where('api_key_hash', hash).getFirst();
  }

  /// no password login for this guard
  @override
  Future<Model<dynamic>?> attempt(
      Map<String, dynamic> credentials, String guard) async => null;

  /// no token to make: the key is the token
  @override
  String? createToken(Map<String, dynamic>? userPayload, String guard) =>
      null;
}
```

Add it as a guard, and use the guard on the route:

```dart
'key': AuthGuard(
  driver: ApiKeyAuthDriver(),
  provider: AuthProvider(model: () => User()),
),

Route.get('/me', <dynamic>[
  AuthMiddleware(guard: 'key'),
  (DoxRequest req) => req.auth?.user<User>(),
]);
```

Make each key long and random, like `openssl rand -hex 32`. Then SHA-256 is safe.

For a password login in your driver, `AuthDriver.checkCredentials(credentials, guard, rounds)` gives the user when the password matches. `AuthDriver.reportError(error, stackTrace)` sends an error to the exception handler of the app.

## When the database fails

When the database fails in an access token check, the request gets 401 and the error is reported. Many clients take 401 as "logged out". Turn on `throwOnError` to throw the error:

```dart
AccessTokenAuthDriver(
  expiresIn: const Duration(days: 30),
  throwOnError: true,
)
```

Your [exception handler](../the-basic/errors.md#your-own-handler) then gets the error, and answers 500. To ask the client to try again, return `HttpStatusException(503)` from `render` for a database error, like `PgException` or `MysqlException`.

## Testing {#test-it}

To act as a user in a test, make a token and send it with `withToken`:

```dart
AccessToken token = await Auth().createAccessToken(user);
TestResponse me =
    await client.withToken(token.value!).get('/api/auth/me');
me.expectStatus(200);
```

For a session app, use `client.withSession()`. See [Testing](../digging-deeper/testing.md#log-in-as-a-user).

## Problems

The status codes: 401 means the user is not logged in. 403 means the user may not do this, like a missing ability or a failed [policy](authorization.md). 419 is a session request with no CSRF token. 429 is too many failed logins.

| Error | Cause | Fix |
| --- | --- | --- |
| `LateInitializationError: Field 'config' has not been initialized.` | `Auth.initialize` did not run. `AppAuthProvider` is missing, or the generator did not run. | Add [`AppAuthProvider`](#5-load-the-config-when-the-app-starts), then run `dart run build_runner build`. |
| `401` `Authentication failed` | No `Authorization` header, a bad, expired or revoked token, a deleted user, or a token of another guard. | Send `Authorization: Bearer <token>`. Log in again. |
| `403` `Forbidden` | The token does not have the ability. | Use a token with the ability. See [Token abilities](#abilities). |
| `Invalid argument (guard): no auth guard with this name: "admin"` | A guard name that is not in `guards`. | Fix the name, or add the guard. |
| `Bad state: The auth guard 'api' does not use SessionAuthDriver. ...` | `logout`, `attemptSession` or `loginSession` on a token guard. | Use `revokeToken(req)` to log out a token. |
| `Bad state: The auth guard 'api' does not use AccessTokenAuthDriver.` | An access token method on a JWT or session guard. | Use a guard with `AccessTokenAuthDriver`. |
| `Bad state: The auth guard 'web' does not use JwtAuthDriver.` | `revokeAllTokens`, `forgetUser`, `userFromToken` or `revokeToken` on a session guard. | A session logs out with `logout(req)`. |
| `Bad state: AccessTokenAuthDriver makes tokens with Auth().createAccessToken(user), not login().` | `Auth().login(user)` on an access token guard. | Use `createAccessToken(user)`. |
| `Bad state: revokeToken needs token revocation. ...` | A revoke method on a JWT guard without revocation. | Set `revocation: true`. See [Revoking tokens](jwt.md#revoking-tokens). |
| `Bad state: The table 'auth_access_tokens' has no rotated_at column. ...`{#a-token-table-without-rotated_at} | `rotateAccessToken` on a token table with no `rotated_at` column. | Add the column in a migration: `t.dateTimeTz('rotated_at').nullable();` |
| `401` `The access token was already rotated.` | A second rotate of the same token. | Rotate the new token, not the old one. |
| `401` `The access token is expired.` or `is revoked or does not exist.` | Rotate of an expired or revoked token. | Log in again. |
| `Invalid argument(s) (secret): The JWT secret is empty. ...` | `JwtAuthDriver` with an empty secret. | Set `APP_KEY` with `dox key:generate`. |
| `Invalid argument(s) (secret): The JWT secret is <n> bytes. ...` | A secret shorter than 32 bytes. In `development`, `local`, `test` and `testing` it is only a warning. | Run `dox key:generate`. |
| `Invalid argument(s) (password): The password is too long. ...` | A password longer than 72 bytes. | Limit the length in the DTO. |
| `Invalid argument(s): Set guard or a non-empty guards list, not both.` | `AuthMiddleware` with both `guard` and `guards`, or `guards: []`. | Set one of them. |
| `429` `Too many login attempts. ...` | The [login throttle](#login-throttle). | Wait `retryAfter`. |
| `419` `CSRF token mismatch` | A session POST without the CSRF token. | See [CSRF protection](csrf.md). |
| `403` `Already logged in` | `GuestMiddleware` with no `redirectTo`, for a logged-in user. | Set `redirectTo`, or log out first. |
| `401` `wrong_password` | `logoutOtherDevices` with a wrong password. | Show an error on the form. |
| `Bad state: logoutOtherDevices() needs the endSessionsOnPasswordChange flag` | `logoutOtherDevices` with the flag off. | Turn the [flag](session-login.md#end-other-sessions-when-the-password-changes) on. |

## Next steps

- [Authorization](authorization.md): decide what a user can do.
- [JWT tokens](jwt.md): signed tokens with no token table.
- [Session login](session-login.md): the login for web pages.
- [Step 5: Authentication](../tutorial/05-auth.md): auth in the tutorial app.
