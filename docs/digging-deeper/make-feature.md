---
icon: lucide/folder-plus
---

# Generate a feature

`dox make:feature` reads a short spec file and writes the models, migrations, DTOs, controllers, routes and tests of a feature.

A new feature usually needs the same files for each model. With a spec, you write the fields one time and get a JSON API that has tests. The same spec always gives the same code, and the code is yours to change.

## Your first feature

The app needs the ORM. Add it first:

```bash
dox add orm
```

Write a spec with two models. A customer has many orders:

```yaml title="specs/orders.yaml"
models:
  customer:
    fields:
      name: string|trim|max:100
      email: string|email|unique
    has_many: [order]
  order:
    fields:
      reference: string|max:50|unique
      status: string|in:draft,paid|default:draft
      total: double|min:0
      note: text|nullable
    belongs_to: [customer]
    routes: [index, show, store]
```

List the files with `--dry-run`. This option writes nothing:

```bash
dox make:feature specs/orders.yaml --dry-run
```

Write the files, then run the builder, the migrations and the tests:

```bash
dox make:feature specs/orders.yaml
dox build_runner:build
dox migrate
dart test
```

Start the app with `dox serve`. The API now has these routes:

| Route | What it does |
| --- | --- |
| GET `/api/customers` | Lists the customers, the newest first, 20 for each page. Use `?page=2` for the next page. |
| GET `/api/customers/{id}` | Gives one customer with its orders. |
| POST `/api/customers` | Creates a customer and answers 201. |
| PUT `/api/customers/{id}` | Changes a customer. |
| DELETE `/api/customers/{id}` | Deletes a customer. |
| GET `/api/orders` | Lists the orders, each with its customer. |
| GET `/api/orders/{id}` | Gives one order with its customer. |
| POST `/api/orders` | Creates an order. The body needs `customer_id`. |

These routes are open to everyone. See [Routes that need a user](#routes-that-need-a-user).

## The files

The command writes these files for each model. `<name>` is the model name, like `order`:

| File | What |
| --- | --- |
| `lib/app/models/<name>/<name>.model.dart` | The model with its fields and relations. |
| `db/migration/<time>_create_<table>_table.dart` | The migration for the table. |
| `lib/app/dtos/save_<name>/save_<name>.dto.dart` | The DTO with the validation rules. Only for a model with `store` or `update`. |
| `lib/app/http/controllers/<name>.controller.dart` | The controller. |
| `lib/routes/<name>.dart` | The router with the prefix `/api/<table>`. |
| `test/<name>_test.dart` | The HTTP tests. |

A model with no routes gets only the model and the migration.

The command never changes a file of yours. The one exception is `db/migration/migrations.dart`, which is a generated list.

## The spec

A spec has one key, `models`. Each model has `fields`, and can have `belongs_to`, `has_many`, `routes` and `auth`. A wrong key or rule stops the command, and it writes nothing.

### Fields

A field is a type and its rules, with `|` between them. Write the field name in snake_case:

```yaml
fields:
  title: string|trim|max:120
  views: int|min:0|default:0
  published_at: datetime|nullable
```

Each model already has `id`, `created_at` and `updated_at`.

| Type | Dart type | Column |
| --- | --- | --- |
| `string` | `String` | Text with a maximum of 255 characters. |
| `text` | `String` | Long text. |
| `int` | `int` | A whole number. |
| `bigint` | `int` | A large whole number. |
| `double` | `double` | A number with decimals. |
| `bool` | `bool` | True or false. |
| `datetime` | `DateTime` | A date and time. |

### Rules

A field is required if it has no `nullable` and no `default`.

| Rule | For | Meaning |
| --- | --- | --- |
| `nullable` | all types | The field can be empty. |
| `unique` | all types but `text` and `bool` | No two rows have the same value. Not with `in`. |
| `hidden` | all types | The field is not in the JSON. |
| `default:<value>` | all types but `datetime` | The value when the body does not have the field. Not with `nullable`, `unique`, `email`, `url` or `uuid`. |
| `trim` | text | Removes the spaces at the start and the end. |
| `email`, `url`, `uuid` | text | The text must have this format. Use only one of them. |
| `in:a,b` | text | The text must be one of these values. Not with `min`, `max`, `email`, `url` or `uuid`. |
| `min:<length>`, `max:<length>` | text | The shortest and the longest text. |
| `min:<value>`, `max:<value>` | numbers | The smallest and the largest number. |

The rules go into the DTO. See [Validation](../the-basic/validation.md).

The command stops if Dart or Dox already uses a name, like a model `session` or a field `first`.

### Parents with `belongs_to`

`belongs_to` gives the model a parent. The table gets the column `<parent>_id`, and the body of a create or an update needs it:

```yaml
order:
  belongs_to: [customer]
```

The parent is a model of the spec or a model in `lib/app/models`. Its primary key must be a number with the name `id`.

An option after the parent sets what a delete of the parent does:

```yaml
belongs_to: [customer|nullable, shop|cascade]
```

| Option | Delete of the parent |
| --- | --- |
| none | The API refuses the delete with 409 while the parent has rows. |
| `nullable` | The parent is optional. The rows stay, with no parent. |
| `cascade` | The database deletes the rows together with the parent. |

### Children with `has_many`

`has_many` adds the list of children to the parent model. The `show` route of the parent then gives the children:

```yaml
customer:
  has_many: [order]
```

Each child must be in the spec and must have the `belongs_to`.

### Routes

`routes` selects the routes of a model. The default is all five:

```yaml
routes: [index, show, store]
```

| Name | Route |
| --- | --- |
| `index` | GET `/api/<table>` |
| `show` | GET `/api/<table>/{id}` |
| `store` | POST `/api/<table>` |
| `update` | PUT `/api/<table>/{id}` |
| `destroy` | DELETE `/api/<table>/{id}` |

A `_` in the table name becomes `-` in the path, like `/api/order-items`. For a model with no routes, write `routes: []`.

### Routes that need a user

By default, the routes of a model are open to everyone. Set `auth: true` to put `AuthMiddleware` on all routes of the model:

```yaml
order:
  auth: true
```

This needs auth in the app. Run `dox add auth` first. See [Authentication](../security/authentication.md).

`auth` makes sure that there is a user. It does not check who owns the row. Add this check in the controller, or use a [policy](../security/authorization.md).

## What the API does

Read these rules before you use the API in production.

### A delete can answer 409

If a child in the spec still needs the row, the delete answers 409. Delete the children first, or use `cascade` for the parent.

If a parent is only in your app and its controller has a delete, the command prints the check. Add it before each delete of the parent. Without it, the delete of a parent with rows answers 500.

The command knows only the models of the spec and their parents. If your app has other models that need the row, add a check for them in the controller.

### An update replaces all fields

PUT is a full update. A field that is not in the body gets its default or no value. A required field must be in each update.

A `hidden` field is different, because the client can not see it. With `nullable` or a default, it keeps its old value when the body does not have it. With none of these, it must be in each update.

### Open routes show related rows

`index` and `show` also give the parents, and `show` gives the children. Open routes leave out a model of the spec that has `auth: true`.

Open routes do not leave out a parent that is only in your app. If this parent is `user`, everyone can read the fields of the user that are not hidden. Set `auth: true`, or remove the `preload` call from the controller.

### Open routes can delete protected rows

With `cascade`, an open delete of the parent also deletes its children. This includes children with `auth: true`. Set `auth: true` on the parent too.

### A password is saved as plain text

The command does not hash a field with the name `password`. Hash it in the controller before the save, and add `hidden` to the field:

```dart
user.password = await Hash.makeAsync(body.password);
```

Write the field as `string|min:8|max:72|hidden`. The column needs space for the hash, which has 60 characters. bcrypt takes at most 72 bytes, but `max` counts characters. A password with letters outside ASCII can still be too long.

See [Hashing](../security/hashing.md).

## Add a model later

Put the new model in the same spec and run the command again. It writes only the files that are not there, and shows `keep` for the other files:

```bash
dox make:feature specs/orders.yaml
```

The command does not change your code for a later change in the spec. Do these changes yourself:

- **A new model needs a change in an old model.** The command prints the lines. Add them to the files that it names.
- **You changed a field of an old model.** Change the model, the DTO and the controller, and add a migration.
- **You set `auth: true` for an old model.** Its routes stay open until you add the lines that the command prints.

## The tests

Each model with routes gets a test file. The tests call the routes with `DoxTestClient` and check the answers.

The tests use the database of `.env`. They run the migrations on it, and they delete the rows that they make. To use another database for tests, see [Use a test database](testing.md#use-a-test-database-with-envtesting).

The tests are smaller for these models:

- A model with `auth: true`. The test only checks that a request with no user gets 401.
- A model with a required parent that is not in the spec. The test makes no rows.
- A model with a `unique` field that has less than 10000 possible values. The test makes no rows.

## Next steps

- [`dox make:feature`](../reference/cli.md#dox-makefeature): the command in the CLI reference.
- [Validation](../the-basic/validation.md): add rules to the DTO.
- [Audit](../packages/audit.md): find open routes and other security problems.
- [OpenAPI](../packages/openapi.md): API docs from the controllers and the DTOs.
