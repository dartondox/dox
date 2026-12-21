---
icon: lucide/arrow-left-right
---

# API client

`dox client:generate` writes a typed client for all the routes of your app, for Flutter, Dart or TypeScript.

Your front end calls a route as a function, like `await api.posts.show(1)`. The request and the answer have types, so the compiler finds a wrong field before the app runs.

## Setup

1. Run the builder in the backend folder. Without it, the client has no types. `dox serve` also runs it on each save:

    ```bash
    dox build_runner:build
    ```

2. Run the command in the backend folder. The path is where the file goes, usually in the other project:

    ```text
    my_project/
    ├── api/    the Dox app: run the command here
    ├── app/    the Flutter app: gets lib/api.dart
    └── web/    the web app: gets src/api.ts
    ```

    ```bash
    dox client:generate ../app/lib/api.dart    # Flutter and Dart
    dox client:generate ../web/src/api.ts      # TypeScript
    ```

3. In a Flutter or Dart project, add the `http` package. TypeScript needs no package:

    ```bash
    flutter pub add http
    ```

The command runs the providers of your app, so the database of the app must be reachable.

Run the command again after the API changes. It replaces the whole file, so do not edit the file. It never replaces a file that Dox did not make.

## Create the client

Give the URL of your API. `token` and `headers` are optional. The client sends `headers` with every request:

```dart title="Flutter"
import 'package:my_app/api.dart';

final Api api = Api(
  'https://api.my.app',
  token: savedToken,
  headers: <String, String>{'X-Api-Key': 'my-key'},
);
```

```ts title="TypeScript"
import { Api } from './api';

const api = new Api('https://api.my.app', {
  token: savedToken,
  headers: { 'X-Api-Key': 'my-key' },
});
```

## Call a route

Each controller is one group, and each controller method is one function with the same name. So `PostController.show` is `api.posts.show`:

```dart title="Flutter"
final Post post = await api.posts.show(1);
print(post.title);
```

```ts title="TypeScript"
const post = await api.posts.show(1);
console.log(post.title);
```

### Sending query values

Query values are optional named arguments. In TypeScript, the names are the same as in the JSON, like `per_page`:

```dart title="Flutter"
final PaginationPost page = await api.posts.index(page: 1, perPage: 20);
print('${page.total} posts, ${page.data.length} on this page');
```

```ts title="TypeScript"
const page = await api.posts.index({ page: 1, per_page: 20 });
console.log(page.total, page.data.length);
```

### Sending a body

A route with a [DTO](../the-basic/dto.md) takes the same class in the client:

```dart title="Flutter"
final Post post = await api.posts.store(
  const SavePost(title: 'Hello', body: 'My first post'),
);
```

```ts title="TypeScript"
const post = await api.posts.store({
  title: 'Hello',
  body: 'My first post',
});
```

## Log in

Set `api.token` after the login. Then the client sends it as a bearer token with every request. Set it to null to log out:

```dart title="Flutter"
final AuthLoginResponse login = await api.auth.login(
  const LoginUser(email: 'ann@my.app', password: 'secret'),
);
api.token = login.token;
```

```ts title="TypeScript"
const login = await api.auth.login({
  email: 'ann@my.app',
  password: 'secret',
});
api.token = login.token;
```

## Errors

An answer with an error status throws an `ApiException`. It has the `status`, the `message` of the answer and the full `body`:

```dart title="Flutter"
try {
  await api.posts.show(404);
} on ApiException catch (e) {
  print('${e.status}: ${e.message}');
}
```

```ts title="TypeScript"
try {
  await api.posts.show(404);
} catch (e) {
  if (e instanceof ApiException) console.log(e.status, e.message);
}
```

### Validation errors

A 422 answer throws an `ApiValidationException`. `errors` has the messages of each field, and `error` gives the first message of one field:

```dart title="Flutter"
try {
  await api.posts.store(const SavePost(title: '', body: ''));
} on ApiValidationException catch (e) {
  print(e.errors);           // {title: [...], body: [...]}
  print(e.error('title'));   // the first message, or null
}
```

```ts title="TypeScript"
try {
  await api.posts.store({ title: '', body: '' });
} catch (e) {
  if (e instanceof ApiValidationException) {
    console.log(e.errors);           // { title: [...], body: [...] }
    console.log(e.error('title'));   // the first message, or null
  }
}
```

## Upload a file

In Dart, a file field is an `ApiFile` with a name and the bytes. In TypeScript, give a `File` or a `Blob`:

```dart title="Flutter"
final FileUploadResponse file = await api.files.upload(
  UploadFile(file: ApiFile('note.txt', bytes), note: 'My note'),
);
```

```ts title="TypeScript"
const file = await api.files.upload({
  file: new File(['hello'], 'note.txt'),
  note: 'My note',
});
```

`ApiFile` also takes a `contentType`, like `image/png`.

## Download a file

A route that sends a file gives the bytes: a `Uint8List` in Dart and a `Blob` in TypeScript:

```dart title="Flutter"
final Uint8List bytes = await api.files.download('note.txt');
```

```ts title="TypeScript"
const blob = await api.files.download('note.txt');
```

## Read a key that has no field

In Dart, each class of an answer has `json`, the raw JSON of the answer. Use it for a key that the class does not have. For example, `withCount('posts')` adds `posts_count`:

```dart title="Flutter"
final User user = await api.users.show(1);
print(user.json['posts_count']);
```

In TypeScript, the key is on the object at run time, but the type does not have it.

## Handle a new enum value

In Dart, each enum has a last value `unknown`. An installed app gets it when the server sends a value that you added later, so the old app does not crash. Handle it in a `switch`:

```dart title="Flutter"
final String label = switch (user.status) {
  UserStatus.draft => 'Draft',
  UserStatus.live => 'Live',
  UserStatus.unknown || null => 'Update the app',
};
```

You can not send `unknown` to the server. In TypeScript, a value that the type does not have comes through as its text.

## Clear a value with PATCH

In a PATCH, a field that you do not send keeps its value, and null clears it. In Dart, put the new value in an `ApiValue`:

```dart title="Flutter"
await api.users.patchProfile(
  const PatchProfile(
    bio: ApiValue(null),          // clear
    website: ApiValue('my.app'),  // change
  ),
);
```

In TypeScript, send null or leave the key out:

```ts title="TypeScript"
await api.users.patchProfile({ bio: null, website: 'my.app' });
```

## Find a changed field

When you rename a field in the backend, generate the client again. Each line of the front end that uses the old name then gives a compile error.

## Get exact types

Dox reads the return type and the code of the controller method. It also reads the services, serializers, models and `Pagination` that the method uses.

When Dox can not tell the type, for example for free-form JSON, the client gives a plain map or value. Then add a return type to the method, or a [`@Response`](openapi.md#adding-responses) with the type:

```dart
@Response(200, Post)
Future<dynamic> show(DoxRequest req, int id) async {
  // ...
}
```

The [OpenAPI annotations](openapi.md#describe-a-route) also make the types and the comments of the client better.

The client does not know a [response handler](../the-basic/response.md#change-every-response) that wraps all answers, like `{'data': ...}`, so its types do not match such an app.

## Call the API from a browser

A web app or Flutter web on another domain needs [CORS](../security/cors.md). Browsers do not accept `'*'` for the `Authorization` header, so list it in `headers`:

```dart title="lib/config/cors.dart"
CORSConfig cors = CORSConfig(
  enabled: true,
  origin: 'https://my.app',
  headers: <String>['Content-Type', 'Authorization'],
);
```

## Use another generator

If you prefer another generator, write the OpenAPI files and give them to it. For example `openapi-typescript`, which needs TypeScript 5:

```bash
dox openapi:generate
npx openapi-typescript storage/openapi/openapi.json -o ../web/src/api.d.ts
```

## Next steps

- [OpenAPI](openapi.md): describe the routes and the answers.
- [DTOs](../the-basic/dto.md): the request classes that the client sends.
- [CORS](../security/cors.md): let a web page on another domain call the API.
