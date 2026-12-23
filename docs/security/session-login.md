---
icon: lucide/app-window
---

# Session login

The session guard of `dox_auth` keeps the login of a web page user in the session.

The browser sends the session cookie, so there is no token. Do the [setup](authentication.md#setup) of the Authentication page first. The guard needs `SessionMiddleware` and `CsrfMiddleware`. See [Session](../the-basic/session.md) and [CSRF protection](csrf.md).

## Configuring the session guard

Use `SessionAuthDriver`. Its only option is `hashRounds`, the bcrypt cost of your stored hashes (default 10):

```dart title="lib/config/auth.dart"
import 'package:dox_auth/dox_auth.dart';
import 'package:my_app/app/models/user/user.model.dart';

AuthConfig authConfig = AuthConfig(
  defaultGuard: 'web',
  guards: <String, AuthGuard>{
    'web': AuthGuard(
      driver: SessionAuthDriver(),
      provider: AuthProvider(model: () => User()),
    ),
  },
);
```

The session keeps only the user id, so a deleted user is logged out on the next request. By default the session is in the cookie. An old copy of the cookie then works until the session `lifetime` ends, also after logout. If logout must end old cookies, use the cache [session driver](../the-basic/session.md#drivers).

## Logging in

`attemptSession` checks the password and keeps the login in the session. It gives false for a wrong email or password:

```dart
bool ok = await Auth().attemptSession(req, credentials);
```

Login and logout both change the CSRF token. See [After login](csrf.md#after-login).

### Logging in without a password

`loginSession` logs a user in with no password check, for example after register:

```dart
Auth().loginSession(req, user);
```

### Logging out

`logout` removes the login and all session data:

```dart
Auth().logout(req);
```

### The controller

This controller answers JSON, for a front end with axios or Inertia:

```dart title="lib/app/http/controllers/session.controller.dart"
import 'package:dox_auth/dox_auth.dart';
import 'package:dox_core/dox_core.dart';
import 'package:my_app/app/dtos/auth/auth.dto.dart';
import 'package:my_app/app/models/user/user.model.dart';

@Inject()
class SessionController {
  /// POST /register: make an account and log in.
  Future<DoxResponse> register(DoxRequest req, RegisterUser body) async {
    User user = User()
      ..name = body.name
      ..email = body.email
      ..password = await Hash.makeAsync(body.password);
    await user.save();

    Auth().loginSession(req, user);
    return response(user).statusCode(201);
  }

  /// POST /login: check the email and password, keep the login.
  Future<User?> login(DoxRequest req, LoginUser body) async {
    Auth auth = Auth();
    bool ok = await auth.attemptSession(req, <String, dynamic>{
      'email': body.email,
      'password': body.password,
    });
    if (!ok) {
      throw UnAuthorizedException(message: 'Wrong email or password');
    }
    return auth.user<User>();
  }

  /// GET /me: the logged-in user.
  User? me(DoxRequest req) {
    return req.auth?.user<User>();
  }

  /// POST /logout: remove the login and all session data.
  Map<String, bool> logout(DoxRequest req) {
    Auth().logout(req);
    return <String, bool>{'logged_out': true};
  }
}
```

### Answering an HTML form

For an HTML form, answer with a redirect. The method then returns `Future<DoxResponse>`. For the form token, see [CSRF protection](csrf.md#html-forms):

```dart
if (!ok) {
  req.session.flashErrors(<String, dynamic>{
    'email': 'Wrong email or password',
  });
  return back(req);
}
return redirect('/dashboard');
```

## Adding the routes

Put the session and CSRF middleware on the web router only, so the API routes have no session:

```dart title="lib/routes/web.dart"
import 'package:dox_auth/dox_auth.dart';
import 'package:dox_core/dox_core.dart';
import 'package:my_app/app/http/controllers/session.controller.dart';
import 'package:my_app/app/http/controllers/web.controller.dart';

class WebRouter extends Router {
  @override
  List<dynamic> get middleware => <dynamic>[
    const SessionMiddleware(),
    const CsrfMiddleware(),
  ];

  @override
  void register() {
    Route.get('/ping', (WebController c) => c.pong);

    Route.post('/register', <dynamic>[
      RateLimit(max: 5, name: 'register'),
      (SessionController c) => c.register,
    ]);
    Route.post('/login', <dynamic>[
      RateLimit(max: 5, name: 'login'),
      (SessionController c) => c.login,
    ]);
    Route.get('/me', <dynamic>[
      AuthMiddleware(),
      (SessionController c) => c.me,
    ]);
    Route.post('/logout', <dynamic>[
      AuthMiddleware(),
      (SessionController c) => c.logout,
    ]);
  }
}
```

To send a guest to the login page, see [Redirecting guests](authentication.md#redirecting-guests).

## Ending sessions when the password changes {#end-other-sessions-when-the-password-changes}

By default a session stays logged in after a password change, so a stolen session still works. Turn on the `endSessionsOnPasswordChange` flag. A password change then ends all sessions of the user:

```dart title="lib/config/auth.dart"
AuthConfig authConfig = AuthConfig(
  defaultGuard: 'web',
  guards: guards,
  flags: const AuthFlags(endSessionsOnPasswordChange: true),
);
```

A session from before you turned the flag on can stay after a password change. To end all old sessions one time, change `APP_KEY` with no `previousKeys`, or clear the cache session store.

### Keeping the current session

The flag also ends the session that changes the password. To keep it, call `updateSessionPasswordHash` after `save()`. Give a fully loaded user, because a user with no password column ends the session:

```dart
user.password = await Hash.makeAsync(newPassword);
await user.save();
Auth().updateSessionPasswordHash(req, user);
```

## Logging out other devices

`logoutOtherDevices` ends all other sessions of the user and keeps this one. It checks the password from a form, and needs the flag above:

```dart
/// POST /logout-others: end the sessions on other devices.
Future<Map<String, bool>> logoutOthers(
    DoxRequest req, ConfirmPassword body) async {
  await (req.auth as Auth).logoutOtherDevices(req, body.password);
  return <String, bool>{'done': true};
}
```

`ConfirmPassword` is a DTO with one `password` field. A wrong password gets 401 with the code `wrong_password`. Put a rate limit on the route, like on a login.

## Next steps

- [Authentication](authentication.md): the setup, the routes and the `Auth` API.
- [Session](../the-basic/session.md): the session config and drivers.
- [CSRF protection](csrf.md): the token for forms.
