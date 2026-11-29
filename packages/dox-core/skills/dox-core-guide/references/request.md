# Request input (raw values)

These values are not checked. Use a DTO to check input. Ask for `DoxRequest` in the controller:

```dart
String? name = req.input('name');          // query or body. The body wins.
String city = req.input('user.city', 'x');  // dot key, with a default
Map<String, dynamic> all = req.all();
Map<String, dynamic> some = req.only(<String>['name', 'email']);
bool remember = req.boolean('remember');
int page = req.integer('page', 1);
String? token = req.header('X-Token');
String? bearer = req.bearerToken();
String? theme = req.cookie('theme');
RequestFile? file = req.file('image');
String ip = req.ip();
```

More request helpers:

```dart
req.path();                   // '/admin/users/5'
req.fullUrl();                // 'https://example.com/admin/users/5?tab=info'
req.scheme();                 // 'http' or 'https'
req.isSecure();               // true for https
req.protocolVersion;          // '1.0', '1.1' or '2.0'
req.routeIs('admin.users.*'); // true when the route name matches
req.isJson();                 // true for a JSON body
req.hasFile('image');         // true when the field holds a file
```

With `AppConfig(tls: ...)`, `scheme()` gives `https`, `isSecure()` gives true and `fullUrl()` starts with `https://`.
`protocolVersion` is `2.0` only when `AppConfig(http2: true)` is set and the client used HTTP/2.

`req.takeOverResponse()` tells Dox that your code sends the response. Dox then sends nothing more.
Your code must end the response:

```dart
Future<void> handle(DoxRequest req) async {
  req.takeOverResponse();
  HttpResponse res = req.httpRequest.response; // HttpResponse from dart:io
  res.write('done');
  await res.close();
}
```

Upload a file with a DTO, so Dox checks its type and size:

```dart
@Dto()
class UploadImage {
  @Image()
  @MaxSize('5MB')
  final RequestFile image;

  const UploadImage({required this.image});

  static const DtoSchema<UploadImage> schema = $UploadImageDto;
}
```

A temp upload file is deleted when the response is sent. Save it (`store`, `moveTo`) before you return.
`store()` comes from the `dox_storage` package. Add it to `pubspec.yaml` and import it:

```dart
import 'package:dox_core/dox_core.dart';
import 'package:dox_storage/dox_storage.dart';

@Inject()
class UploadController {
  Future<Map<String, String>> upload(UploadImage input) async {
    String path = await input.image.store('images');
    return <String, String>{'path': path};
  }
}
```

Docs: https://dartondox.dev/latest/the-basic/request/
