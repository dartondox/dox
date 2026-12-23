---
icon: lucide/lock-keyhole
---

# Encryption

`Crypt` encrypts a value with your `APP_KEY`, so nobody else can read or change it.

Dox uses the same key for cookies and the cookie session driver. Do not encrypt passwords: [hash](hashing.md) them.

## Setup

The key is `APP_KEY` in `.env`. Make a new random key of 32 letters and digits with the CLI:

```bash
dox key:generate
```

!!! warning
    Keep `APP_KEY` in `.env` or in the secrets of your host. Never put it in code or in git.

The key must have 32 characters and must not be a sample key, or the app does not start. In `development`, `local`, `test` and `testing` it only prints a warning.

## Encrypting values

Use `encryptString` for text, and `encrypt` for any JSON value:

```dart
String secret = Crypt.encryptString('card-1234');

String data = Crypt.encrypt(<String, dynamic>{'id': 5});
```

You can not search or compare encrypted values, because the same value gives a different result each time.

## Decrypting values

Use `decryptString` or `decrypt` to get the value back:

```dart
String card = Crypt.decryptString(secret); // 'card-1234'

Map<String, dynamic> map = Crypt.decrypt(data);
```

A changed text, or a text made with another key, throws a `DecryptException`, and the client gets 400. With the `decryptServerError` [core flag](../reference/app-config.md#core-flags), it is a reported 500. The old keys in `previousKeys` also decrypt. See [Rotating the key](#change-the-key-key-rotation).

## Using your own key

Use `AESEncryptor` to encrypt with a key that is not `APP_KEY`:

```dart
import 'package:dox_core/dox_core.dart';

String encoded = AESEncryptor.encode('Hello world', secret);
String decoded = AESEncryptor.decode(encoded, secret); // 'Hello world'
```

To also try old keys in `decode`, give `previousSecrets: Dox().config.previousKeys`.

### One key per purpose

Give each use its own `purpose`. A value made for one purpose does not decrypt with another:

```dart
String encoded =
    AESEncryptor.encode(text, secret, purpose: 'app:invoice');
AESEncryptor.decode(encoded, secret, purpose: 'app:invoice');
```

### The key of a purpose

If another service must read a value, it needs the 32-byte key of the purpose. `KeyDerivation.forAppKey` gives it for `APP_KEY`. The purposes of Dox are `KeyDerivation.encrypt` (the default), `KeyDerivation.cookie`, `KeyDerivation.jwt` and `KeyDerivation.signedUrl`:

```dart
import 'dart:typed_data';

Uint8List key = KeyDerivation.derive(secret, 'app:invoice');
Uint8List appKey = KeyDerivation.forAppKey('app:invoice');
```

### Associated data

Bind a value to a context, like a cookie name, with `associatedData`. `decode` needs the same value:

```dart
String encoded =
    AESEncryptor.encode(text, secret, associatedData: 'theme');
AESEncryptor.decode(encoded, secret, associatedData: 'theme');
```

## Encrypted cookies

`DoxCookie` encrypts its value with `APP_KEY` by default, and `req.cookie(key)` decrypts it:

```dart
return response().cookie(DoxCookie('theme', 'dark'));  // encrypted

String? theme = req.cookie('theme');                    // decrypted
```

For a plain text cookie, set `encrypt: false`. Read the raw value with `decrypt: false`:

```dart
DoxCookie('theme', 'dark', encrypt: false);             // plain text

String? raw = req.cookie('theme', decrypt: false);      // as sent
```

`req.cookie(key)` gives null when the cookie was changed, was made with another key, or was made for another cookie name. To decrypt a raw cookie value yourself, use `DoxCookie.decrypt(name, value)`.

## Rotating the key {#change-the-key-key-rotation}

Change `APP_KEY` from time to time, or when a person who knew it leaves the team. A new key alone logs out every user and stops JWT tokens signed with the old key. With `previousKeys`, users stay logged in:

1. Copy the current `APP_KEY` to `APP_PREVIOUS_KEYS`.
2. Run `dox key:generate`. It writes a new `APP_KEY`. Now `.env` has both:

    ```bash title=".env"
    APP_KEY=<the new key from dox key:generate>
    APP_PREVIOUS_KEYS=<the old APP_KEY>
    ```

3. Read it in the env class, and give it to `AppConfig`:

    ```dart title="lib/config/env.dart"
    List<String> get appPreviousKeys => <String>[]; // APP_PREVIOUS_KEYS=a,b
    ```

    ```dart title="lib/config/app.dart"
    AppConfig(
      appKey: env.appKey,
      previousKeys: env.appPreviousKeys,
    )
    ```

4. Deploy. Every instance must get the new env at the same time.
5. Wait until the old cookies, JWT tokens and signed URLs expire: the session `lifetime`, the `maxAge` of your own cookies, the `expiresIn` of the JWT driver, and the `expires` of your signed URLs. A signed URL with no `expires` stops when you remove the old key, so make it again.
6. Encrypt the values that you stored with `Crypt` again, because only the old key can read them.
7. Remove the old key from `APP_PREVIOUS_KEYS` and deploy again.

`APP_PREVIOUS_KEYS` can hold many keys, with commas between them. A JWT secret that is not `APP_KEY` needs its own `previousSecrets`. See [JWT tokens](jwt.md#changing-the-secret).

### When the key leaked

!!! warning
    Do not put a leaked key in `previousKeys`. A person who has it can make cookies and JWT tokens that Dox accepts. Change `APP_KEY` with no `previousKeys`. This logs out every user.

## Next steps

- [Hashing](hashing.md): store passwords.
- [Signed URLs](signed-urls.md): links that nobody can change.
- [Session](../the-basic/session.md): the cookie session driver.
