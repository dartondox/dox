---
icon: lucide/file-code
---

# API docs with OpenAPI

Turn on OpenAPI docs for the blog API, open the docs page, and make the docs better with annotations. Dox makes the docs from your code, so they stay up to date.

## What you need

- The blog API from the [tutorial](../tutorial/01-create-project.md), or any Dox app.
- `build_runner` and `dox_builder`. A new app has both, and `dox_core` has `dox_openapi`.

## 1. Write the config

`build_runner` writes `openApiRegistry` to `lib/generated/openapi.g.dart`, with your routes, DTOs and models. Pass it to an `OpenApiConfig`:

```dart title="lib/config/openapi.dart"
import 'package:dox_core/dox_core.dart';
import 'package:blog/generated/openapi.g.dart';

OpenApiConfig openApi = OpenApiConfig(
  info: Info(title: 'Blog API', version: '1.0.0'),
  registry: openApiRegistry,
);
```

Add it to `AppConfig`:

```dart title="lib/config/app.dart"
import 'package:blog/config/openapi.dart';

AppConfig appConfig = AppConfig(
  // ...
  /// OpenAPI docs (config/openapi.dart)
  openApi: openApi,
);
```

## 2. Build and start

Build the code and start the server:

```bash
dart run build_runner build --delete-conflicting-outputs
dox serve
```

The docs routes are on, because `.env` has `APP_ENV=development`.

## 3. Open the docs page

Open `http://localhost:3000/docs`. It is a [Scalar](https://github.com/scalar/scalar) page with every route and "Try it" buttons. The app now has three new routes:

| Route | What it gives |
| --- | --- |
| `GET /docs` | the Scalar docs page (HTML) |
| `GET /openapi.json` | the OpenAPI 3.1 document as JSON |
| `GET /openapi.yaml` | the same document as YAML |

`POST /api/posts` already has its request body, its 401 and its 422. You wrote no docs code for them. For the full list, see [What Dox fills in for you](../packages/openapi.md#what-dox-fills-in-for-you).

### How a DTO becomes a schema {#5-see-how-a-dto-becomes-a-schema}

Dox changes each [DTO](../the-basic/dto.md) into a schema with the rules of each field. This is the `SavePost` DTO of the tutorial:

```dart title="lib/app/dtos/save_post/save_post.dto.dart"
@Dto()
class SavePost {
  @Trim()
  @Length(min: 3, max: 100)
  final String title;

  @Trim()
  @MinLength(10)
  final String body;

  const SavePost({required this.title, required this.body});

  static const DtoSchema<SavePost> schema = $SavePostDto;
}
```

This is its schema in `/openapi.json`:

```json
"SavePost": {
  "type": "object",
  "title": "SavePost",
  "properties": {
    "title": {"type": "string", "minLength": 3, "maxLength": 100},
    "body": {"type": "string", "minLength": 10}
  },
  "required": ["title", "body"]
}
```

When you change a rule, run `build_runner` again.

## 4. Make the docs better {#6-make-the-docs-better}

Add `@Summary`, `@Description`, `@Tags` and `@Response` to a controller method. `store` returns a `DoxResponse`, so the builder can not see its body. `@Response` gives it:

```dart title="lib/app/http/controllers/post.controller.dart"
@Inject()
class PostController {
  @Summary('List all posts')
  @Description('Newest posts are not first. There is no paging yet.')
  Future<List<Post>> index(DoxRequest req) async {
    return Post().all();
  }

  @Summary('Create a post')
  @Tags(<String>['Posts'])
  @Response(201, Post, description: 'The new post')
  Future<DoxResponse> store(SavePost body) async {
    Post post = Post()
      ..title = body.title
      ..body = body.body;
    await post.save();
    return response(post).statusCode(201);
  }

  // ...
}
```

Run `dart run build_runner build` again and restart the app. The result:

```json
"get": {
  "tags": ["Post"],
  "summary": "List all posts",
  "description": "Newest posts are not first. There is no paging yet.",
  "operationId": "PostController.index",
  "responses": {
    "200": {
      "description": "Successful response",
      "content": {
        "application/json": {
          "schema": {
            "type": "array",
            "items": {"$ref": "#/components/schemas/Post"}
          }
        }
      }
    },
    "500": {}
  }
},
"post": {
  "tags": ["Posts"],
  "summary": "Create a post",
  "operationId": "PostController.store",
  "responses": {
    "201": {
      "description": "The new post",
      "content": {
        "application/json": {
          "schema": {"$ref": "#/components/schemas/Post"}
        }
      }
    },
    "401": {},
    "422": {},
    "500": {}
  }
}
```

- `@Response(201, Post)` replaces the empty 200.
- `@Tags(['Posts'])` moves the route to the group "Posts" in the docs page.
- `@Summary('...')` and `@Description('...')` set the text.

For all annotations, see [OpenAPI: describing a route](../packages/openapi.md#describe-a-route).

## 5. Turn it off in production {#7-turn-it-off-in-production}

The docs routes are on only when `APP_ENV` is development or local. With `APP_ENV=production` all three routes give 404:

```bash
# 404
curl -o /dev/null -w '%{http_code}\n' http://localhost:3000/docs
# 404
curl -o /dev/null -w '%{http_code}\n' http://localhost:3000/openapi.json
```

To show the docs on staging, but never in production, set `enabled` yourself:

```dart title="lib/config/openapi.dart"
import 'package:blog/config/env.dart';

OpenApiConfig openApi = OpenApiConfig(
  enabled: env.appEnv != 'production',
  info: Info(title: 'Blog API', version: '1.0.0'),
  registry: openApiRegistry,
);
```

!!! warning
    `enabled: true` in production shows every route of your API to anyone. Do it only for a public API.

To serve files made at build time, see [OpenAPI: production setup](../packages/openapi.md#production-setup).

## Check it

Read the start of the document:

```bash
curl -s http://localhost:3000/openapi.json | head -n 5
```

```text
{
  "openapi": "3.1.0",
  "info": {
    "title": "Blog API",
    "version": "1.0.0"
```

Open `http://localhost:3000/docs`, find "Create a post" under "Posts", and send a request with "Try it".

## Next steps

- [OpenAPI](../packages/openapi.md): all the options, Swagger UI and login schemes.
- [Validation rules](../the-basic/validation-rules.md): the rules and their JSON Schema keys.
- [Environments](environments.md): set `APP_ENV`.
