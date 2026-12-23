---
icon: lucide/key-round
---

# JWT tokens

The JWT guard of `dox_auth` logs a user in with a signed token, so the app needs no token table.

A **JWT** works until it expires, unless you turn on [revocation](#revoking-tokens). Do the [setup](authentication.md#setup) of the Authentication page first. For a walkthrough, see the [JWT auth guide](../guides/jwt-auth.md).

## Configuring the JWT guard

Use `JwtAuthDriver`. `secret` signs the tokens and must be at least 32 bytes, so `APP_KEY` works:

```dart title="lib/config/auth.dart"
import 'package:dox_auth/dox_auth.dart';
import 'package:my_app/app/models/user/user.model.dart';
import 'package:my_app/config/env.dart';

AuthConfig authConfig = AuthConfig(
  defaultGuard: 'api',
  guards: <String, AuthGuard>{
    'api': AuthGuard(
      driver: JwtAuthDriver(
        secret: SecretKey(env.appKey),
        expiresIn: const Duration(days: 7),
        // the token holds only the user id
        minimalPayload: true,
        // lets logout stop a token before it expires
        revocation: true,
      ),
      provider: AuthProvider(model: () => User()),
    ),
  },
);
```

| Option | Default | What it does |
| --- | --- | --- |
| `secret` | required | the key that signs tokens, at least 32 bytes |
| `algorithm` | `JWTAlgorithm.HS256` | the signing algorithm. A token with another algorithm is rejected |
| `expiresIn` | `Duration(hours: 1)` | how long a token is valid |
| `issuer` | none | the `iss` claim. When set, the check also reads it |
| `hashRounds` | 10 | the bcrypt cost of your stored hashes. See [Password hash cost](authentication.md#password-hash-cost) |
| `userCacheTtl` | off | keep the user of a token in memory for this time. See [Caching the user](#caching-the-user) |
| `previousSecrets` | none | old secrets to check tokens after a key change. See [Changing the secret](#changing-the-secret) |
| `minimalPayload` | false | put only the user id in new tokens. See [Small tokens](#small-tokens) |
| `revocation` | false | turn on [token revocation](#revoking-tokens) |
| `revocationStore` | the default store | the cache store for revoked tokens |

A token works only on its own guard.

## Issuing JWT tokens

The controller and the routes are the same as for [access tokens](authentication.md#issuing-tokens), with two changes. On register, `Auth().login(user)` gives a token with no password check:

```dart
String? token = Auth().login(user);
```

On logout, revoke the token. This needs `revocation: true`:

```dart
await Auth().revokeToken(req);
```

`attempt` checks the password and gives a JWT, or null.

### Reading the token of a request

Get the token of the `Authorization` header yourself:

```dart
String? token = JwtAuthDriver.bearerToken(req);
```

## Small tokens

Anyone can read the payload of a JWT, because it is signed, not secret. By default the token holds the user without the `hidden` fields. Set `minimalPayload: true`, so the token holds only the user id:

```dart
JwtAuthDriver(secret: SecretKey(env.appKey), minimalPayload: true)
```

## Revoking tokens

Turn on revocation to let logout stop a token at once. The driver keeps revoked tokens in a [cache store](../digging-deeper/cache.md):

```dart
JwtAuthDriver(
  secret: SecretKey(env.appKey),
  revocation: true,
  revocationStore: 'auth',
)
```

!!! warning
    Give auth its own cache store, like `redis` with its own prefix, and never flush it. A flush brings revoked tokens back until they expire. Revoked tokens also work while the store is down.

### Logging out one token

Revoke the bearer token of the request:

```dart
await Auth().revokeToken(req);
```

### Logging out a user on all devices

Revoke all tokens of a user, for example after a password change or a ban. Tokens made after the call still work:

```dart
await Auth().revokeAllTokens(user.id);
```

## Caching the user

The driver loads the user from the database on each request. `userCacheTtl` keeps the user in memory for that time. A ban or a change to the user then shows only after that time, unless you drop the user from the cache with `forgetUser`. This needs revocation:

```dart
JwtAuthDriver(
  secret: SecretKey(env.appKey),
  revocation: true,
  userCacheTtl: const Duration(minutes: 1),
);

await Auth().forgetUser(user.id);
```

Requests in that time share one user object, so do not change it for one request.

### Dropping a user from every guard

In code that does not know the guard, like a package, use the static methods. They drop the user from the cache of each guard that uses the same table. Turn on `revocation` for them. Without it, only the isolate that makes the call drops the user, and the other isolates and servers keep it until `userCacheTtl` ends:

```dart
await Auth.forgetCachedUser(user);
await Auth.forgetCachedUserById('users', 1);
bool cached = Auth.hasUserCache; // true when a guard caches users
```

## Changing the secret

New tokens are signed with `secret`, and old tokens are also checked with the old secrets. If the secret is `APP_KEY`, do the steps of [Rotating the key](encryption.md#change-the-key-key-rotation). For a separate JWT secret, give the old one to the driver:

```dart
JwtAuthDriver(
  secret: SecretKey(env.jwtSecret),
  previousSecrets: <JWTKey>[SecretKey(env.jwtOldSecret)],
)
```

Remove the old secret when `expiresIn` has passed. To log out everyone, change the secret and keep no old secrets. Never keep a leaked secret in the list: a person who has it can make tokens.

With `secret` set to `APP_KEY` and no `previousSecrets`, the driver uses `AppConfig.previousKeys`. Give `previousSecrets: []` to turn this off.

## Checking tokens in another service

Another service that checks the tokens needs the HMAC key of the driver, not `secret`. With HMAC, a service that has this key can also make tokens:

```dart
JWTKey key = driver.signingKey;
```

## Next steps

- [Authentication](authentication.md): the setup, the routes and the `Auth` API.
- [JWT authentication](../guides/jwt-auth.md): register, login and logout, step by step.
- [Cache](../digging-deeper/cache.md): set up the store for revoked tokens.
