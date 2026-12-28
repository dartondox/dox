## Unreleased

- New: the OpenAPI builder reads a constant in a route path, for example `Route.get(Paths.users, ...)` or `Route.group('$api/users', ...)`. Before, it read only plain strings.
- New: the OpenAPI builder reads the routes in the same sequence as the app. It starts at `register()` of each router. It continues in the groups and in the functions that the router calls, also in other files. The path of each route then has all of its prefixes.
- New: the OpenAPI builder reads `Route.any` and `Route.match`. Before, a route of `Route.any` could get the docs of a different controller.
- New: the build gives a warning for a route if it cannot read the full path. In an obfuscated build, such a route can have no OpenAPI docs.
- Fixed: a route of `Route.resource(..., parameter: 'photo')` could have no OpenAPI docs, because the builder always used `{id}`.

## 3.3.0

- Fix: a `double`, `num` or `String` field of a model reads a decimal column on each database. Before, a `double?` field failed on Postgres, a `String?` field failed on MySQL and SQLite, and a `double?` field failed on SQLite for a whole number. A value that already has the type of the field does not change. `update()` and `forceFill()` on a model set the field with the same conversion, so `forceFill({'title': 5})` on a `String` field now sets `'5'`. Before, it threw an error. `increment()` does the same for a number field. It does not change a `String` field: call `refresh()` to read the new value. The builder makes this code only when the file of the model imports a dox_orm that has `$decimalColumns`. With an older dox_orm, the code of these fields does not change. Run build_runner again to get the fix.
- Fixed: the OpenAPI document gave a path parameter the type of the model when the controller takes a `@DoxModel` argument. It now has the type of the primary key of the model. A parameter with `Route.bind` has the type string. This also corrects `dox describe` and the typed API client, which can now call `api.blogs.show(1)`. It needs dox_core 3.3.0 or later. With an older dox_core, `openapi.json` shows the keys `x-dox-arg` and `x-dox-model`. They are valid OpenAPI and do no harm.
- Fixed: the OpenAPI document counted an `@Inject` class, a router or a provider in the arguments of a controller method as a path parameter.
- Changed: the schema of an enum now has the name of the enum in `title`.
- New: the builder writes `lib/generated/describe.g.json`, which has the fields, relations, computed getters and scopes of each `@DoxModel`. The command `dox describe` reads this file.
- New: the OpenAPI document has the exact type of more answers, with no annotations. The builder reads the code of the controller method, and of the services, serializers and models that it uses. If the builder is not sure of a type, the document has no type for that answer.
- Changed: some schema names are different. A page of users is `Pagination_User`, not `Pagination`. A `@Dto` or a model with its own `toJson()` has a second schema for its answers, for example `Post_Json`. If you make code from the OpenAPI document, make it again.
- Changed: the document shows the keys that are always in an answer as `required`, and the status code that the code sets.
- Fixed: a model column with a custom `cast` or with `beforeSave` had the type of the Dart field, but the server can send another type. Now it has no type.
- Fixed: a 204 or 304 answer had a body schema when the annotation gave a type.
- Faster: the `readObject()` code of a `@Dto` first tries the keys in the order of the DTO fields, with no loop. At the first different key, it continues with a loop and keeps the values that it has. The checks, the rules and the error messages do not change. The builder makes this code only when the file of the DTO imports a dox_core that has the new methods of `JsonBodyReader`. With an older dox_core, the builder makes the same code as before.
- Fixed: the generated code of a DTO with a `List<dynamic>` field had a local variable with no use.
- Changed: the builder also finds the JSON classes of a `dox_core` that has them from `dox_convert`. With an older builder, `dox_core` 3.3.0 gets the slower code.

## 3.2.7

- Faster: a `@Dto` gets `readObject()`, which reads a JSON request body with no map. The builder makes this code only when the file of the DTO imports a dox_core that has `JsonBodyReader`. With an older dox_core, the builder makes the same code as before.
- These DTOs do not get `readObject()`, and Dox reads them from the map as before:
  - A DTO with `@RequiredIf`, `@RequiredWith`, `@ExcludeIf` or a similar rule.
  - A DTO with a rule that compares two fields, for example `@Confirmed` or `@Same`.
  - A DTO with a file field.
  - A DTO with a nested DTO that has a custom rule or an async rule.

## 3.2.6

- Faster: the generated JSON code of a `@Dto`, a `@Serialize()` class and a `@Serialize()` serializer. The code writes the keys 8 bytes at a time and keeps the write position in a local variable. The builder makes this code only when the file of the class imports a dox_core that has `JsonBlockWriter`. With an older dox_core, the builder makes the same code as before. The code of a DTO with a `Maybe` field does not change.
- Fixed: the generated JSON code did not compile when a file of a `@Dto` or a `@Serialize()` serializer had a type with the import prefix `dto`, `writer`, `serializer` or `items`. Now the generated names do not hide these prefixes.

## 3.2.5

- Fix: a model with a mixin `on Model` (like `HasRoles` of dox_permission) lost `writeJson()` and `readJson()`, so its JSON took the slower `toJson()` path. The mixin brought `Model` into the supertypes of the model, and the check saw the JSON methods of `Model` itself. Now the members of `Model` (and of the classes above it) do not count. A model still gets no `writeJson()` when the model, a class above it or a mixin (also a mixin of a mixin, from any package) declares `toJson`, `toMap`, `columnsToMap`, `convertToMap`, `setComputedValues` or `writeJson`. The getter `$jsonHidden` is now on that list too. Run build_runner again to get the fast writer back. The JSON does not change.

## 3.2.4

- New: a model gets `readJson()` (`JsonReadable` of dox_annotation) next to `writeJson()`, with the same checks. A `switch` on the key gives the value that `toJson()` has for a column. A relation, a computed value, a hidden key, an unknown key, and a row that needs the full `toJson()` give `missing`. Then the template engine reads the key from the `toJson()` map that it keeps for the render. Thus a relation map is made, and a computed getter runs, one time for each render, as before. Run build_runner again to get it. An older dox_annotation gets no `readJson()`.

## 3.2.3

- Fix: a nested `@Dto` from an import with `show` or `hide` made code that did not compile, because the generated `$NameDto` and `$writeName` were hidden. Now the build stops with a clear message. In a plain `@Serialize()` class, such a field goes to the JSON encoder.
- New: `@Serialize()` on a `Serializer` subclass. When `convert()` has local variables and then one `return` of a map literal with constant string keys, the `.g.dart` part gets a JSON writer. The writer writes the same JSON as the map of `toJson()`, with no map. It runs each local variable and each value one time, in the same order. A nested map literal, a nested `@Serialize()` serializer, a model and a plain `@Serialize()` class get direct calls. A plain class value is checked for its class at run time: a subclass goes to the JSON encoder. Dox finds the writer by the exact class of the object, so a subclass with its own `convert()` never gets the writer of its parent. Other shapes (a collection `if`, `for` or spread, a key that is not constant, an `if` statement, a `return` that is not a map literal, `super`, an own `toJson()`) get no writer and a build warning. They keep the map.
- New: `@Serialize()` on a plain class. Its public final fields are written as JSON, with the keys and values of a `@Dto` (snake_case keys, `@Name`, ISO 8601 dates, enum names). The part also gets `$NameToMap()` for `CoreFlags.sdkJsonEncoder`. A plain class with its own `toJson()`, an abstract class, a generic class, a class that extends another class or has a mixin, and a `@Dto` class get no writer and a build warning. A call to the writer of a class in another file is made only when the file can see the generated functions (an `export ... show` can hide them).
- New: `lib/generated/container.g.dart` puts the JSON writer of each `@Serialize()` class into the container (`c.jsonWriter(...)`). A class in a file with no `part '<file>.g.dart';` gets no line and a build warning. It warns about a serializer that extends a `@Serialize()` serializer with no `@Serialize()` of its own.
- New: the OpenAPI docs show a plain `@Serialize()` class with its JSON keys.
- Fix: a DTO type with a capital X in its name (like `Xray`) made wrong `toMap()` code. Now the code is right.
- Fix: a nullable list of dates, enums or DTOs with their own `toJson()` made JSON writer code that did not compile. Now the code reads the field one time into a local.
- Fix: a DTO field with the name of a type of the generated code (like `num`) made code that did not compile. Now the local gets the suffix `Value`.
- The generated DTO code is easier to read: locals and JSON parts have the names of their fields, and the parameters have full names. The code does the same and is as fast. Run `dart run build_runner build` to get the new code.
- Fix: the `toMap()` of a `@Dto` did not compile for a map whose values can be null, for example `Map<String, Address?>` or `Map<String, DateTime?>`. It also did not compile for a list or map of a DTO with a capital `X` in its name, for example `List<XmlView>`. Now both compile. Run `dart run build_runner build` to get the new code.
- Fix: a `@Dto` field of a DTO type that can be null, or a list or map of DTOs, used the fields of the class of the value, not of the declared class. For example, a `PublicUser? owner` field that held a `PrivateUser` (a DTO that implements `PublicUser`) put the extra fields of `PrivateUser` in the JSON. Now the JSON has only the fields of the declared class, the same as `toMap()`. A nested DTO from a file that has no `JsonRun` also uses `toMap()` of the declared class now. Run `dart run build_runner build` to get the new code.
- Faster: the code of a `@Dto` writes its JSON with no look-up. The fixed parts of the JSON (the keys, the commas and the brackets) are put together into `JsonRun`s at build time. A nested DTO, and a list of DTOs, texts, numbers or `bool`s, get direct calls. Each DTO gets a public function `$writeName(Name o, JsonWriter w)` for this. For the list of 1 to 50 items of the HttpArena JSON test, the encode time goes from 7.5 µs to 3.4 µs. On the same data and machine, `JSON.stringify` of Bun takes 3.3 µs. A DTO with a `Maybe` field still writes each key with `key()`, because the place of its comma is not fixed. It is made only when the dox_annotation of the app has `JsonRun`.
- Faster: a model gets a `writeJson()` method. The JSON encoder of dox_core calls it for a response, and the model writes its JSON with no `Map` in between. The keys have the order of `toJson()`: the columns, the eager relations, the preloaded relations, then the computed values. `hidden` is applied. For a row that needs more (`makeHidden`, `makeVisible`, `visibleFields`, a `with...()` aggregate, a `pivot` key, or a class that extends the model), `writeJson()` writes the map of `toJson()`. A model gets no `writeJson()` when it has its own `toJson()`, `toMap()`, `columnsToMap()`, `convertToMap()` or `setComputedValues()`, a column with `beforeSave`, or the same key two times. It is made only when the dox_orm of the app has `Model.$jsonHidden` and the dox_annotation has `JsonWriter`, so the code still compiles with older packages. Run `dart run build_runner build` to get the new code.
- New: the schema of a `@Dto` gets a `writeObject()` method, so a controller can return the DTO. It writes the JSON of `toMap()` with no `Map` in between. A DTO class with its own `toJson()` gets none. It is made only when the dox_annotation of the app has `JsonObjectWriter`.

## 3.2.2

- Faster: a model gets a `$columnValue(column)` method, a switch that gives one value of `columnsToMap()` without making the whole map. dox_orm reads the relation keys of each row with it. It is made only when the dox_orm of the app has `Model.$columnValue`, so the code still compiles with an older dox_orm. A column with `beforeSave` is not in the switch: it falls back to `columnsToMap()`. A model with its own `columnsToMap()` gets no switch.
- Faster: `fromMap()` read a date column from the row map two or three times. It now reads it once. The result is the same. Run `dart run build_runner build` to get the new code.

## 3.2.1

- New: a default that reads the global `env` (like `env.appEnv`) stopped the app with a stack overflow. Now `load()` throws a clear `StateError` that says to use the getter directly.
- Fix: a run of capitals in an env getter name is one word now. `dbURL` read `DB_U_R_L`, now it reads `DB_URL`. Also `jwtTTL` => `JWT_TTL` and `httpURLPath` => `HTTP_URL_PATH`. Names like `s3Bucket` and `oauth2ClientId` do not change. If your `.env` has a key like `DB_U_R_L`, rename it, or use `@EnvKey('DB_U_R_L')`.
- Fix: `@EnvKey` through a const variable (`const k = EnvKey('X');` then `@k`) was ignored. Now it is read.
- Fix: an env getter named `r` or `reader` made `env.g.dart` fail to compile. The generated `load()` now uses `$r` and `$reader`.
- Fix: an instance field in a `@DoxEnv()` class was not read from the env, with no warning. Now it is a build error that says to use a getter.
- Fix: in a `@DoxEnv()` class, a getter body that uses another getter saw the default of that getter, not the loaded value. So `String get appUrl => 'http://localhost:$appPort';` gave port 3000 even with `APP_PORT=4000`. Now a getter body runs on the loaded env and sees the real values. A key that is set still wins over the body. A default that throws still stops the app in `load()`. Run `dart run build_runner build` to get the new `env.g.dart`.

## 3.2.0

- New: the job builder moved here from dox_queue. It writes `lib/generated/jobs.g.dart` with every `@Job()` class, the same file as before. It runs only in an app that has dox_queue in `dependencies` or `dev_dependencies`. (When the build can not read the app's `pubspec.yaml`, it runs when the app can import dox_queue.) If your `build.yaml` names the builder `dox_queue:jobs`, change it to `dox_builder:jobs`.
- Breaking: this dox_builder needs dox_queue 3.2 or newer. With dox_queue 3.1, both packages have a builder for `jobs.g.dart`, and `build_runner` stops at start with "outputs collide". Run `dart pub upgrade` to move both together. An app that must stay on dox_queue 3.1 turns off the new builder, and the dox_queue 3.1 builder keeps making the file:
  ```yaml
  # build.yaml of the app
  targets:
    $default:
      builders:
        dox_builder:jobs:
          enabled: false
  ```
- New: when the app can import dox_mailer, `jobs.g.dart` also lists the mail jobs of `Mail.queue()` (`SendQueuedMail` and `SendEncryptedQueuedMail`). So the worker can read them before `Mail.configure()` runs. The saved job names do not change. A dox_mailer without these classes (3.1) gets no mail lines.
- Finds `DoxProvider` classes from `dox_annotation`. Release it together with `dox_annotation` and `dox_core`. An app must upgrade dox_builder together with dox_core, or its providers are not found.
- New: the OpenAPI schema of a model reads `visibleFields`, like `hidden`: with a list, only its keys are in the schema. Needs the next dox_orm for `toJson()` to match.
- New: `onTrashed()` counts as a model hook, so a model with only that hook gets `hasModelHooks`. Needs the next dox_orm.
- New: models get `$copyColumnsFrom()`. It copies every column field from another model of the same class. `refresh()` in the next dox_orm uses it, so it works for columns with a cast or a `beforeGet`. Nothing else calls it, so reads and saves do no extra work.
- New: models read `@HasManyThrough` and `@HasOneThrough`. Needs the next dox_orm.
- New: DTOs read `@Dto(trim: true)`, `@Dto(coerce: true)` and `@Dto(attributes: {...})`. Needs the next dox_validation.
- New: `@After` and `@Before` take `'today'`, `'tomorrow'`, `'yesterday'` and the input key of another `DateTime` field. New `@AfterOrEqual` and `@BeforeOrEqual`. A text that is not a date, a word or a `DateTime` field stops the build. The words and fields work with any dox_validation. `@AfterOrEqual` and `@BeforeOrEqual` need the next dox_validation.
- New: DTOs read `@RequiredUnless`, `@RequiredWithout`, `@RequiredWithoutAll`, `@Filled`, `@Present`, `@Prohibited`, `@ProhibitedIf`, `@ExcludeIf` and `@ExcludeUnless`. Each one on an always-required field stops the build, like `@RequiredIf`. Needs the next dox_validation.
- New: the rules `@Different` and the field compare rules check the whole field on a `List` field, not each item. Rules that name another key stop the build when they name a Dart field name in place of the input key.
- A DTO that uses none of these gets the same code as before.
- OpenAPI: a controller method that calls `req.authorize(...)` gets a `401` and a `403` answer in the docs. A `@Response` with the same status wins.
- OpenAPI: a controller method that calls `req.validateSchema(...)`, or `req.validate<T>()` with no request class found, gets a `422` answer. A `@Response(422, ...)` wins. Needs the next dox_core.
- OpenAPI: a controller method that calls `Gate.authorize(...)` gets a `403` answer in the docs. A `@Response(403, ...)` wins.
- DTOs: a DTO with no `@RequiredIf` or `@RequiredWith` field (and no nested DTO with one) now writes `usesRequiredWhen => false`. Then the check does not keep each converted value, which saves work. Needs the next dox_validation.
- New: DTO code reads the DTO flags of `ValidationFlags` at run time: `dtoAllErrors`, `dtoRejectEmptyList` and `dtoMaybeRejectsEmpty`. All are off by default, so the checks work as before. The builder writes this code only when the app's dox_validation has `DtoState.allErrors`. With an older dox_validation it writes the old code, so it still compiles.
- New: a model `@BelongsTo` field passes its name as `relation:` to `belongsTo()`, for the dox_orm flag `belongsToKeyFromRelation`. The builder writes it only when the app's dox_orm has the `relation:` parameter. With an older dox_orm the code does not change.
- Fix: `@OrDefault()` on a `Maybe<T>` field no longer stops the build. A bad value gives `Maybe.missing()`.
- Fix: a nested DTO deeper in lists and maps, like `List<List<A>>` or `Map<String, List<A>>`, now runs its `validate()` and its async rules. Before, only one level (`List<A>`, `Map<String, A>`) was found. So after `build_runner`, an app may now get errors from these deeper DTOs that were skipped before.

## 3.1.3

- Version bump only, to match the other packages.

## 3.1.2

- DTOs: `@Describe('...')` on a field sets `description` in its JSON Schema (the generated `toJsonSchema()` and the OpenAPI docs). It wins over the `///` doc comment. Needs dox_validation 3.1.2.

## 3.1.1

- DTOs: `@Dto(emptyStringsToNull: true)` makes the generated code read `""` as `null` (needs the next dox_validation).
- DTOs: `@OrDefault()` makes a bad value of that field give its default (or `null`) instead of an error. A field with `@OrDefault()` and no default that is not nullable stops the build.

## 3.1.0

- Fix: the JSON Schema pattern of `@AlphaDash` now allows digits, like the check does (needs dox_validation 3.1.0). The OpenAPI output of a DTO with `@AlphaDash` changes.
- Fix: in generated DTO code, `@RequiredIf` and `@RequiredWith` now run after all fields are converted. Before, a rule on a field read the raw value of a field that comes after it, like `' PRO '`, not `'pro'` after `@Trim` and `@Lowercase`. Run `build_runner` to get the new code.
- Fix: `reload()` and preload now set a nullable `@HasOne`, `@BelongsTo`, `@MorphOne` or `@MorphTo` field to null when the related row is gone. Before, the field kept its old value. Run `build_runner` to get the new code.
- Fix: `reload()` and preload now set a `@HasMany`, `@ManyToMany` or `@MorphMany` field to an empty list when there are no related rows. Before, the field kept its old list. Run `build_runner` to get the new code.
- Behavior change: a nullable list relation, like `List<Tag>? tags`, is now `[]` (not `null`) after a preload with no rows.
- DTOs: `@RequiredIf('type', 'company')` and `@RequiredWith(['phone'])` from `dox_validation`. The field is required only when the condition is true. Use them on a nullable field, a `Maybe` field or a field with a default. On an always-required field the build stops with a clear error.
- DTOs: the build stops when `@RequiredIf`, `@RequiredWith`, `@Same` or `@Confirmed(other:)` names a Dart field (like `accountType`) instead of its input key (`account_type`). The check would never match. It also stops for a `@DateFormatted` format with a letter it does not know.
- DTOs: in a `@Dto(strict: true)` class, the key that `@Confirmed` reads (like `password_confirmation`) is not an unknown key.
- New: DTO file rules `@MinSize('10KB')`, `@MimeTypes(['image/png', 'image/*'])` and `@Dimensions(minWidth:, maxWidth:, minHeight:, maxHeight:, width:, height:, ratio:)`. They need dox_validation 3.1.0 or newer. A bad size or a `@Dimensions()` with no limit stops the build.
- New: `@ManyToMany(withPivot: [...], withTimestamps: true)` is passed to the ORM, so the relation reads the extra pivot columns. Needs dox_orm 3.1.0 or newer.
- New: the model builder makes the code for `@MorphMany`, `@MorphOne` and `@MorphTo` (polymorphic relations). A `@MorphTo` field has no model: its type is the field type, like `Model<dynamic>`, and its morph name is the field name in snake_case. The OpenAPI model schema has these relation keys too. Needs dox_orm 3.1.0 or newer.

## 3.0.2

- **Breaking: column and JSON keys can change.** Please read this before you update.
  - Digits are no longer split off. Before, `address2` gave the key `address_2`. Now it gives `address2`.
  - A name you give is used exactly as written. Before, `@Column(name: 'userID')` gave `user_i_d`. Now it gives `userID`. The same is true for `@Computed(name:)`, and for `primaryKey`, `createdAt` and `updatedAt` in `@DoxModel`.
  - DTO input keys change the same way: a field `line2` now reads the key `line2`, not `line_2`.
  - What to do: run `build_runner` and look for changed keys in the generated files. Then rename the column in a migration. Or keep the old key with `@Column(name: 'address_2')` (or `@Name('line_2')` on a DTO field).
- Fix: types from an import with a prefix (`import 'other.dart' as o;`) keep the prefix in the generated code, like `o.Role`, `List<o.Role>`, `EnumCast(o.Role.values)` and `o.$InnerDto`. Before, the code did not compile. This works in models, DTOs, env classes and scopes.
- Fix: `@Column(cast: ...)` now works for a model in a `part` file. The cast is read from the AST of the field.
- Fix: table names, column keys and relation keys are escaped in the generated code (`\`, `'` and `$`).
- Fix: a private class (like `_AdminRouter` or `@Inject() class _Cache`) is no longer put in `container.g.dart`, where it did not compile. The build shows a warning with the class and file.
- Fix: container errors now show the file and line of the problem.
- New: a constructor parameter of an abstract type gets the one container class that implements it. When two or more classes implement it, the build stops and names them.
- Fix: the OpenAPI builder reads the files in path order, so `openapi.g.dart` does not change between builds.
- Fix: the OpenAPI builder finds routes with a prefixed dox_core import, like `dox.Route.get(...)`. Only the `Route` class of dox_core counts.
- Fix: the OpenAPI builder stops with a clear error when two controllers, two `@Security` classes or two schema classes have the same name in two files. Before, one silently replaced the other. Dox finds them by name at runtime, so a new name would not match. Rename one of them.
- Fix: OpenAPI annotations count only when they come from a Dox package (`package:dox_...`). An app class with the same name, like `Summary`, is no longer read as one.
- Faster builds: the container, DTO list and OpenAPI builders skip `.g.dart` files. They also look at the text of a file first, and only resolve it when it can hold what they look for.
- Change: the model, DTO and env builder runs on `lib/` only by default. Before, it also ran on `test/`, `bin/` and `tool/`. A package with models or DTOs in `test/` adds this to its `build.yaml`:

    ```yaml
    targets:
      $default:
        builders:
          dox_builder:
            generate_for: ["lib/**", "test/**"]
    ```

## 3.0.1

- Version bump only, to match the other packages.

## 3.0.0

- The first stable release.

## 3.0.0-rc.1

- `lib/generated/dtos.g.dart` is now written for every app, also with no `@Dto`. The list is empty then. So the app can always have `dtos: dtos` in `AppConfig`. An app here is a package that imports `AppConfig` (from dox_core). Other packages with no DTO still get no file. The empty list is `final`, not `const`, so `dtos: dtos` does not trigger the `avoid_redundant_argument_values` lint.

## 3.0.0-alpha.17

- New: models get `setColumnValue(column, value)`. It sets a field by its column name, and returns false when the value is not of the field type. `model.increment()` and `model.decrement()` of dox_orm use it to set the field. The generated code needs the dox_orm that has `Model.setColumnValue()`. Run build_runner again after you update.

## 3.0.0-alpha.16

- Version bump only, to match the other packages.

## 3.0.0-alpha.15

- Change: the container builder finds every class that extends `DoxProvider` and writes `c.provider<...>` for it.

## 3.0.0-alpha.14

- New: the openapi builder reads `@Security` on middleware classes and writes them to `OpenApiRegistry.security`.

## 3.0.0-alpha.13

- Version bump only, to match the other packages.

## 3.0.0-alpha.12

- Fix: a route inside `Route.group('/web-auth', registerWebAuth)` lost the group prefix when the callback was a method or function, not a closure. The builder now reads that method with the prefix, also for nested groups. The route call in `openapi.g.dart` now has the full path, like `/web-auth/login`.

## 3.0.0-alpha.11

- Version bump only, to match the other packages.

## 3.0.0-alpha.10

- The app-wide files are now written to `lib/generated/`: `lib/generated/container.g.dart`, `lib/generated/dtos.g.dart` and `lib/generated/openapi.g.dart`. This keeps them out of the top of `lib/`. Import them from `package:<app>/generated/...`. Delete the old files in `lib/` after you run `dart run build_runner build`.
- Model part files (like `user.model.g.dart`) still sit next to their source file.

## 3.0.0-alpha.9

- New: `lib/container.g.dart` builder. It finds every `@Inject()` class, every class that extends `Router`, every class that implements `DoxService` and every `@DoxModel` in `lib/`. It writes `registerContainer(IocContainer c)`, which makes each class with its constructor. Constructor parameters come from the container by type. Optional parameters that the container can not give keep their default. Required nullable ones get `null`.
- The build stops with a clear message for a required parameter the container can not give, for a dependency cycle (it shows the chain, like `A -> B -> A`), and for an abstract or generic `@Inject()` class. Two classes with the same name work: every import has a prefix.
- OpenAPI: typed routes (`Route.get<C>(path, (C c) => c.method)`) and `Route.resource(path, ControllerClass)` are read too.
- Generates the query scopes: an extension with one method for each `@Scope()` method, and `globalScopes` for `@Scope(global: true)`.
- Generates the column casts: `fromMap()` and `columnsToMap()` use the `cast` of `@Column()`. `bool` and enum fields get a cast without `cast`.
- Run `dart run build_runner build` to get the new code.

## 3.0.0-alpha.8

- Version bump only, to match the other packages.

## 3.0.0-alpha.7

- The generated `fromMap()` takes a `DateTime` from the driver as it is. It only parses a string.
- New generated `columnsToMap()` with the columns only. `convertToMap()` adds the relations to it.
- Models with no `beforeGet` hook get `readsRowDates => true`, so their rows skip the date to string step. A `beforeGet` hook still gets dates as strings.
- `tableColumns`, `preloadList`, `timestampsColumn` and the relation matchers are `const`, so no new list or map is made on each call.
- Run `dart run build_runner build` to get the new code.

## 3.0.0-alpha.6

- Version bump only, to match the other packages.

## 3.0.0-alpha.5

- `@DoxModel(timestamps: false)` makes a model without `createdAt` and `updatedAt`. `createdAt: null` or `updatedAt: null` turns off only one.
- The primary key field has the type of `@DoxModel(primaryKeyType: ...)`. It was always `int?`. The default is still `int`. The OpenAPI model schema uses the same type.
- Fix: a preloaded relation with a two word name (like `userInfo`) was missing from `toJson()`. The generator looked for `user_info` in the preload list, but the list has `userInfo`.
- Fix: the OpenAPI route scanner now puts one `/` between a group and a route path, like the router does.

## 3.0.0-alpha.4

- Version bump only, to match the other packages.

## 3.0.0-alpha.3

- Version bump only, to match the other packages.

## 3.0.0-alpha.2

- Needs Dart 3.13 or newer.
- All dependencies updated to their latest versions.
- New builder `dox_builder:openapi`. It writes `lib/openapi.g.dart` with the OpenAPI docs of the app: it reads the `Route.*` calls, the controllers, the `@Dto` classes and the models. It writes nothing when the package has no controllers.
- `DtoJsonSchema`, `ModelSchema` and `JsonSchemaReader`: the JSON Schema of a `@Dto` class, a model or any Dart type. Other builders can use them.
- New: the DTO generator. For each `@Dto` class it writes `$<Name>Dto` (a `const DtoSchema<Name>`) into the `.g.dart` part: plain `if` checks per field, the converter, `fromMap`, `toMap` and the JSON Schema. It stops the build with a clear error for a bad DTO (a field that is not final, a type that is not supported, a rule that does not fit, a bad regex, ...).
- New builder `dox_builder:dtos`. It writes `lib/dtos.g.dart` with every DTO of the app, for `AppConfig(dtos: dtos)`. Two DTOs with the same name stop the build.
- `DtoReader`: the one place that knows DTO keys. The OpenAPI docs use the same keys as the DTO (snake_case by default, `@Name`, `@Dto(keyCase:)`).
- OpenAPI: `@Regex` (was `@Pattern`). `@Format` is removed. Form requests are removed.
- Fix: the OpenAPI route list has the full path, with the `Router` prefix and `Route.group()` prefixes. Two `'/'` routes in two groups now each get their docs.
- OpenAPI path params: every positional argument that is not the request and not a DTO.
- New: `@DoxEnv()` classes get `_$<Class>` in the `.g.dart` part. Each getter is read from the env once, converted to its type (String, int, double, num, bool, Uri, Duration, enum, List<String>) and kept in a final field. A getter body is the default. A nullable getter is optional. `load()` throws one `EnvException` with every missing or bad key.

## 3.0.0-alpha.1

- Version 3 of Dox. All Dox packages now share one version.
- Needs Dart 3.6 or newer.
- See the [release notes](https://github.com/dartondox/dox/pull/112) for all main changes.
- Works with analyzer 5 and 6.

## 2.0.0

- Bug fix on the builder

## 1.0.4

- Change `newQuery` to `query()` and deprecate `newQuery`
- Bug fix on `save()`

## 1.0.3

- Bug fixed on eager/preload data missing in `toMap` response.
- Auto convert camelCase variable into snake_case column.

## 1.0.2

- Bug fixed .dox_model_generator.g.part  from .dart which is not specified

## 1.0.1

- Bug fixed on soft deletes and custom table name

## 1.0.0

- Dox Builder
