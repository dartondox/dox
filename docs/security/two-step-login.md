---
icon: lucide/key-square
---

# Two-step login

A two-step login (2FA) asks for a password, then for a code, and you can build it with access tokens.

Your app makes and checks the code. `dox_auth` gives the tokens:

1. Step one checks the password with `once()`, and gives a short token with only the `2fa:pending` ability.
2. Step two checks the code, rotates the token, and gives the new token all abilities with `setAccessTokenAbilities`.
3. Each route that needs the second step uses a middleware that refuses `2fa:pending` tokens.

This page starts from the [access token](authentication.md#access-tokens) setup.

## The controller

Write the two steps in one controller. `TwoFactorCode` is a DTO with one `code` field:

```dart title="lib/app/http/controllers/two_factor.controller.dart"
import 'package:dox_auth/dox_auth.dart';
import 'package:dox_core/dox_core.dart';
import 'package:my_app/app/dtos/auth/auth.dto.dart';
import 'package:my_app/app/dtos/two_factor_code/two_factor_code.dto.dart';
import 'package:my_app/app/models/user/user.model.dart';

@Inject()
class TwoFactorController {
  /// POST /api/auth/login, step one: check the password. The token
  /// works 10 minutes, and only for step two.
  Future<Map<String, dynamic>> login(DoxRequest req, LoginUser body) async {
    Auth auth = Auth(ip: req.ip());
    bool ok = await auth.once(<String, dynamic>{
      'email': body.email,
      'password': body.password,
    });
    if (!ok) {
      throw UnAuthorizedException(message: 'Wrong email or password');
    }
    AccessToken token = await auth.createAccessToken(
      auth.user<User>()!,
      name: 'login',
      abilities: <String>['2fa:pending'],
      expiresIn: const Duration(minutes: 10),
    );
    // send the code to the user here, for example by mail
    return <String, dynamic>{'token': token.value, 'two_factor': true};
  }

  /// POST /api/auth/two-factor, step two: check the code. Give a new
  /// token for a full login. The step-one token ends.
  Future<Map<String, dynamic>> verify(
      DoxRequest req, TwoFactorCode body) async {
    Auth auth = req.auth as Auth;
    AccessToken token = auth.currentAccessToken!;
    if (!token.abilities.contains('2fa:pending')) {
      throw ForbiddenHttpException();
    }
    if (!_codeIsGood(auth.user<User>()!, body.code)) {
      throw UnAuthorizedException(message: 'Wrong code');
    }
    // a new token with the expiresIn of the driver. It has 2fa:pending.
    AccessToken full = await auth.rotateAccessToken(token);
    // all abilities, like a normal login
    await auth.setAccessTokenAbilities(full, <String>['*']);
    return <String, dynamic>{'token': full.value};
  }

  /// Check the code with your own two-step code. Make each code expire,
  /// and limit the wrong tries per user.
  bool _codeIsGood(User user, String code) {
    throw UnimplementedError('check the two-step code');
  }
}
```

`verify` checks `abilities.contains('2fa:pending')`, not `tokenCan`, because `tokenCan` is also true for `*`. Rotate first, then set the abilities, so no token has `*` when a step fails.

## The middleware

Refuse a step-one token on the routes of a logged-in user. Put the middleware after `AuthMiddleware()`:

```dart title="lib/app/http/middleware/two_factor.middleware.dart"
import 'package:dox_auth/dox_auth.dart';
import 'package:dox_core/dox_core.dart';

/// Lets a request through only when its token did the second step.
/// Put it after AuthMiddleware.
dynamic requireTwoFactor(DoxRequest req) {
  Auth? auth = req.auth as Auth?;
  if (auth == null || auth.currentAccessToken == null) {
    throw UnAuthorizedException();
  }
  if (auth.currentAccessToken!.abilities.contains('2fa:pending')) {
    throw ForbiddenHttpException();
  }
  return req;
}
```

## The routes

Use `TwoFactorController.login` as the login route, and add the step-two route with a rate limit:

```dart
Route.post('/auth/login', <dynamic>[
  RateLimit(max: 5, name: 'login'),
  (TwoFactorController c) => c.login,
]);
Route.post('/auth/two-factor', <dynamic>[
  RateLimit(max: 5, name: 'two-factor'),
  AuthMiddleware(),
  (TwoFactorController c) => c.verify,
]);
```

Also limit the wrong codes for each user. See [Using the throttle in your own login](authentication.md#using-the-throttle-in-your-own-login). By default, a `RateLimit` counts by ip.

!!! warning
    A route without `requireTwoFactor` still takes a step-one token. Register must give no token, and every other place that gives a token must also do both steps.

## Next steps

- [Authentication](authentication.md#abilities): token abilities and rotation.
- [Using the throttle in your own login](authentication.md#using-the-throttle-in-your-own-login): limit the wrong codes for each user.
- [Rate limiting](rate-limiting.md): limit the requests of each ip.
- [Mail](../digging-deeper/mail.md): send the code by mail.
