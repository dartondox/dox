---
icon: lucide/package
---

# DTOs

A **DTO** (data transfer object) is a typed class that describes and checks the input of a request.

A DTO is a class with `@Dto()`. Each field has a Dart type and some [rules](validation.md#rules). Bad input gets 422, and your method does not run.

## Creating a DTO

Make a DTO with the CLI. It writes `lib/app/dtos/<name>/<name>.dto.dart`:

```bash
dox make:dto CreateUser
```

Run the generator after each change to a DTO. `dox serve` does this for you on every save:

```bash
dox build_runner:build
```

## Defining fields

Each field is a final field and a parameter of the constructor. Put rules on a field as annotations:

```dart title="lib/app/dtos/create_user/create_user.dto.dart"
import 'package:dox_core/dox_core.dart';

part 'create_user.dto.g.dart';

@Dto()
class CreateUser {
  @Trim()
  @Length(min: 3, max: 50)
  final String name;

  @Email()
  final String email;

  @Min(18)
  final int? age; // nullable, so optional

  const CreateUser({required this.name, required this.email, this.age});

  static const DtoSchema<CreateUser> schema = $CreateUserDto;
}
```

Keep the `part` line and the `schema` line.

A field that is not nullable and has no default is required. See [Required and optional fields](validation.md#required-and-optional-fields).

### Field types

These field types work:

| Dart type | JSON | Query and form data |
| --- | --- | --- |
| `String`, `int`, `double`, `num`, `bool` | the same JSON type | text, converted |
| `DateTime` | an ISO 8601 string | the same |
| an `enum` | the name, like `"admin"` | the same |
| `RequestFile` | not allowed | a file part |
| a `@Dto` class | an object | bracket keys: `address[city]` |
| `List<T>` | an array | `tags=a&tags=b` or `tags[]=a` |
| `Map<String, T>` | an object | bracket keys: `meta[color]` |

In JSON, "18" is not an integer. See [Types in detail](validation-rules.md#types-in-detail).

### Numbers as text in JSON

Read numbers and bools that a client sends as text in JSON:

```dart
@Dto(coerce: true)
class UpdateStock {
  final int count; // {"count": "18"} gives 18
  final bool active; // {"active": 1} gives true

  const UpdateStock({required this.count, required this.active});
}
```

### Nested objects and lists

A field can be another `@Dto` class, or a list of them:

```dart
@Dto()
class CreateOrder {
  final Address address;

  @MinItems(1)
  final List<OrderItem> items;

  const CreateOrder({required this.address, required this.items});

  static const DtoSchema<CreateOrder> schema = $CreateOrderDto;
}
```

An error in a nested value has a path key, like `items.1.quantity`.

### Input keys

The input key is the field name in snake case. Use `@Name` to set another key:

```dart
final String firstName; // key: first_name

@Name('emailAddress')
final String email; // key: emailAddress
```

To use the field names as they are, set `@Dto(keyCase: KeyCase.field)`. To make an unknown key an error, set `@Dto(strict: true)`. See [Keys and DTO options](validation-rules.md#keys-and-dto-options).

## Registering DTOs

Give the list of all DTOs in `lib/generated/dtos.g.dart` to the app config. A new app already has this line:

```dart title="lib/config/app.dart"
import 'package:my_app/generated/dtos.g.dart';

AppConfig appConfig = AppConfig(
  dtos: dtos,
);
```

## Using a DTO in a controller

Add a parameter with the DTO type. Dox checks the request before your method runs:

```dart
@Inject()
class UserController {
  Future<User> store(CreateUser body) async {
    User user = User()
      ..name = body.name
      ..email = body.email;
    await user.save();
    return user;
  }
}
```

A method can have one DTO parameter, next to others like `DoxRequest` and path params. See [Controller: parameters](controller.md#parameters).

### Validating inside the method

To check the input at a later point in the method, call `validate`. Bad input throws the 422 error:

```dart
CreateUser data = await req.validate<CreateUser>();
```

### Body and query string

Dox reads the query or the body, not the two together:

| Request | Dox reads |
| --- | --- |
| GET, HEAD, DELETE | the query string |
| POST, PUT, PATCH | the body (JSON, form or multipart) |

Set `source` to select the source, on the DTO or on one call:

```dart
@Dto(source: Source.query) // on the DTO
class SearchUsers { ... }

await req.validate<SearchUsers>(source: Source.query); // for one call
```

Path params are not part of a DTO. See the [Pagination](../guides/pagination.md) guide for a full query DTO.

### Uploaded files

A `RequestFile` field reads a file from a multipart request. Add [file rules](validation-rules.md#files) to check its type and size:

```dart
@Image()
@MaxSize('2MB')
final RequestFile avatar;

@Mimes(<String>['pdf', 'docx'])
final List<RequestFile> documents;
```

To save the file, see [Request: uploaded files](request.md#form-data-file).

## When validation fails

Bad input gets 422 with one message for each field. See [The error response](validation.md#the-error-response).

## Converting a DTO

To build a DTO from a map, turn it into a map or get its JSON Schema, see [Validating a map](../packages/validation.md#validating-a-map).

## Returning a DTO

Return a DTO, or a list of them, from a controller. Dox sends it as JSON, with the same keys that the DTO reads:

```dart
@Dto()
class ProductView {
  final int id;
  final String productName;
  final DateTime? soldAt;

  const ProductView({
    required this.id,
    required this.productName,
    this.soldAt,
  });
}
```

```dart
ProductView show(DoxRequest req) {
  return const ProductView(id: 1, productName: 'Book');
}
```

The client gets this JSON:

```json
{"id": 1, "product_name": "Book", "sold_at": null}
```

These rules apply:

- A `DateTime` becomes ISO 8601 text. An enum becomes its name.
- A `Maybe` field with no value is not in the JSON.
- A DTO with its own `toJson()` sends the map of that method.

## Using a DTO in other places

- [OpenAPI docs](../guides/api-docs-with-openapi.md#5-see-how-a-dto-becomes-a-schema): each DTO becomes a schema. A `///` comment or `@Describe('...')` on a field becomes its description.
- [MCP tools](../packages/mcp.md#tools-that-take-a-dto): extend `McpDtoTool<T>` to get the checked object.
- [Flutter](../guides/share-code-with-flutter.md): import `dox_validation` in a shared package, and check a form before you send it.

## Testing

Make a DTO directly to skip the checks:

```dart
CreateUser input = const CreateUser(name: 'Ann', email: 'ann@dox.dev');
```

To test the checks, use `safeValidateMap`. See [Validating without throwing](../packages/validation.md#validating-without-throwing). `@Unique` and `@Exists` need a test database.

## Next steps

- [Validation](validation.md): rules, messages and custom checks.
- [Validation rules](validation-rules.md): every rule and option.
- [Request](request.md): raw input and files.
