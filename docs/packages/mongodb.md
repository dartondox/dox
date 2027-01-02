---
icon: simple/mongodb
---

# MongoDB

`dox_mongo` gives your app MongoDB models with typed queries, so a value of the wrong type does not compile.

A model is one collection. A document can contain other documents and lists. For Postgres, MySQL or SQLite, use the [ORM](../database/index.md).

## Setup

Add the package, its builder and `build_runner`:

```bash
dart pub add dox_mongo dev:dox_mongo_builder dev:build_runner
```

### Set the connection string

Add a key for the connection string to the [env class](../digging-deeper/env.md):

```dart title="lib/config/env.dart"
String get mongoUrl => 'mongodb://localhost:27017/blog';
```

Then set the key in `.env`. The path of the connection string is the name of the database:

```py title=".env"
MONGO_URL=mongodb://app:secret@localhost:27017/blog?authSource=admin
```

### Add the config

Put the connection in a config file:

```dart title="lib/config/mongo.dart"
import 'package:dox_mongo/dox_mongo.dart';
import 'package:my_app/config/env.dart';

MongoConfig mongoConfig = MongoConfig(url: env.mongoUrl);
```

| Option | Default | What it does |
| --- | --- | --- |
| `url` | | The connection string. |
| `name` | default | The name of the connection. See [A second connection](#a-second-connection). |
| `database` | the path of `url` | The name of the database. |
| `requestTimeout` | 300 seconds | The longest time that one command can take. |

All isolates of the app use one connection pool. To set its size, add `maxPoolSize` to the connection string. The default is 100.

### Add the provider

Open the connection in a [provider](../digging-deeper/providers.md):

```dart title="lib/providers/mongo_provider.dart"
import 'package:dox_core/dox_core.dart';
import 'package:dox_mongo/dox_mongo.dart';
import 'package:my_app/config/mongo.dart';

class MongoProvider extends DoxProvider {
  @override
  void setup() => Mongo.open(mongoConfig);

  @override
  void shutdown() => Mongo.close();
}
```

Run `dart run build_runner build` to add the provider to `lib/generated/container.g.dart`.

## Models

### Write a model

Add `@MongoModel()` to a class, and `@Field()` to each field that you keep in the database. The file needs a `part` line:

```dart title="lib/app/models/post.dart"
import 'package:dox_mongo/dox_mongo.dart';

part 'post.g.dart';

enum Status { draft, live }

@MongoModel(collection: 'posts')
class Post extends PostGenerator {
  @Field()
  String? title;

  @Field()
  int? views;

  @Field()
  Status? status;

  @Field()
  ObjectId? categoryId;

  @Field()
  List<String>? tags;
}
```

Then run the build:

```bash
dart run build_runner build
```

The build writes `PostGenerator`, which gives the model its `id`, `createdAt` and `updatedAt`. It also writes `PostFields`, the typed fields for your queries.

### Model options

| Option | Default | What it does |
| --- | --- | --- |
| `collection` | the class name in snake case | The name of the collection. |
| `timestamps` | true | Keep `created_at` and `updated_at` in each document. |
| `softDelete` | false | Keep deleted documents. See [Soft deletes](#soft-deletes). |

### Field types

A field can have one of these types:

| Dart type | In MongoDB |
| --- | --- |
| `String`, `int`, `double`, `bool` | string, integer, double, boolean |
| `DateTime` | date |
| `ObjectId` | ObjectId |
| `Decimal128` | decimal |
| `Uint8List` | binary data |
| an enum | a string with the name of the value |
| an `@Embedded()` class | a document |
| `BsonDocument` | a document with any fields |
| `List` of these types | an array |

### Change the name of a field

The database and the JSON have the field names in snake case, so `categoryId` is `category_id`. To use a different name, set `name`:

```dart
@Field(name: 'body')
String? text;
```

### Hide a field

To keep a field out of the JSON, set `hidden`:

```dart
@Field(hidden: true)
String? secret;
```

## Embedded documents

An **embedded document** is a document in a field of a different document. Write a class with `@Embedded()` and a constructor for all its fields:

```dart
@Embedded()
class Author {
  const Author({required this.name, this.city});
  final String name;
  final String? city;
}
```

Then use the class as the type of a field, or as the item of a list:

```dart
@Field()
Author? author;

@Field()
List<Comment>? comments;
```

### Query a field of an embedded document

`PostFields` has the fields of the embedded document too:

```dart
List<Post> posts = await Post()
    .where(PostFields.author.city, 'Yangon')
    .get();
```

## Create documents

### Save a new document

`save()` adds the document and sets its `id`, `createdAt` and `updatedAt`:

```dart
Post post = Post()
  ..title = 'Hello'
  ..author = const Author(name: 'Aye', city: 'Yangon');
await post.save();
```

### Insert many documents

`insertMany()` adds a list of models with as few commands as possible:

```dart
await Post().insertMany(<Post>[
  Post()..title = 'One',
  Post()..title = 'Two',
]);
```

## Find documents

### Find a document by its id

`find()` gives the document, or null when there is none:

```dart
Post? post = await Post().find(id);
```

### Find a document or fail

`findOrFail()` throws a `ModelNotFoundException` when there is no document. Dox then sends a 404:

```dart
Post post = await Post().findOrFail(id);
```

### Find a document by the text of its id

`findByHex()` takes the id as text, for example from a route. It gives null for a text that is not an id:

```dart
Post? post = await Post().findByHex('6b37663784a52f4d298e661d');
```

### Get all documents

`get()` gives all documents that the query finds:

```dart
List<Post> posts = await Post().get();
```

### Get the first document

`getFirst()` gives the first document, or null:

```dart
Post? post = await Post().where(PostFields.title, 'Hello').getFirst();
```

`firstOrFail()` throws a `ModelNotFoundException` as an alternative to null.

## Queries

A new `Post()` is one query, and each call adds to it. Each condition takes a field of `PostFields` and a value of the type of that field:

```dart
Post().where(PostFields.title, 5); // compile error
```

### where

Find the documents where a field has a value:

```dart
List<Post> posts = await Post()
    .where(PostFields.title, 'Hello')
    .where(PostFields.status, Status.live)
    .get();
```

### whereOp

Compare a field with a value. The operators are `Op.eq`, `Op.ne`, `Op.gt`, `Op.gte`, `Op.lt` and `Op.lte`:

```dart
List<Post> posts = await Post()
    .whereOp(PostFields.views, Op.gt, 100)
    .get();
```

### whereIn

Find the documents where a field has one of the values. `whereNotIn()` finds all other documents:

```dart
List<Post> posts = await Post()
    .whereIn(PostFields.title, <String>['One', 'Two'])
    .get();
```

### whereNull

Find the documents that have no value in a field. `whereNotNull()` finds the documents that have a value:

```dart
List<Post> posts = await Post().whereNull(PostFields.author).get();
```

### whereContains

Find the documents where a list has an item:

```dart
List<Post> posts = await Post()
    .whereContains(PostFields.tags, 'dart')
    .get();
```

### orWhere

Each condition has a form that starts with `or`, like `orWhere`, `orWhereOp` and `orWhereIn`:

```dart
List<Post> posts = await Post()
    .where(PostFields.title, 'One')
    .orWhere(PostFields.title, 'Two')
    .get();
```

### whereGroup

Put conditions in parentheses:

```dart
List<Post> posts = await Post()
    .whereNotNull(PostFields.author)
    .whereGroup((WhereGroup<Post> group) {
      group
          .where(PostFields.title, 'Hello')
          .orWhereContains(PostFields.tags, 'dart');
    })
    .get();
```

### orderBy

Sort the documents. The direction is asc or desc, and `orderByDesc()` is the short form for desc:

```dart
List<Post> posts = await Post()
    .orderBy(PostFields.title)
    .orderByDesc(PostFields.createdAt)
    .get();
```

### limit and offset

Get a part of the result:

```dart
List<Post> posts = await Post()
    .orderBy(PostFields.title)
    .offset(10)
    .limit(5)
    .get();
```

### Add conditions in steps

Keep the query in a variable and add a condition when you need it:

```dart
Post query = Post();
if (title != null) query.where(PostFields.title, title);
List<Post> posts = await query.get();
```

### Find out if a document is there

`hasRows()` gives true when the query finds a document. `hasNoRows()` gives the opposite:

```dart
bool taken = await Post().where(PostFields.title, 'Hello').hasRows();
```

### Read a large result

`cursor()` gives the documents one by one, so a large result uses less memory than with `get()`:

```dart
await for (Post post in Post().cursor()) {
  print(post.title);
}
```

### Read only some fields

Write an `@Embedded()` class with the fields that you need, and the server sends only those fields. For the id of the document, write `@Field(name: '_id')`:

```dart
@Embedded()
class PostTitle {
  const PostTitle({required this.id, required this.title});

  @Field(name: '_id')
  final ObjectId id;
  final String title;
}
```

Then give the codec of the class to `getAs()`:

```dart
List<PostTitle> titles = await Post().getAs(const PostTitleCodec());
```

## Update documents

### Save the changes of a model

For a document that is in the database, `save()` sends only the fields that changed:

```dart
post.views = 101;
await post.save();
```

If a different request deleted the document, `save()` throws a `ModelNotFoundException`.

### Update the documents of a query

`update()` changes all documents that the query finds, and gives the number of changed documents:

```dart
int changed = await Post()
    .where(PostFields.title, 'Hello')
    .update(<Change<Post>>[PostFields.status.set(Status.live)]);
```

A query must have a condition before `update()` or `delete()`. To change all documents, add `whereRaw(BsonDocument())`.

### Increment a number

`increment()` adds to a number on the server, so two requests at the same time both count. Give a negative number to subtract:

```dart
await Post()
    .where(PostFields.title, 'Hello')
    .update(<Change<Post>>[PostFields.views.increment()]);
```

### Change a list

`push()` adds an item at the end of a list, and `pull()` removes all items with that value:

```dart
await Post()
    .where(PostFields.title, 'Hello')
    .update(<Change<Post>>[PostFields.tags.push('dart')]);
```

### Remove a field

`unset()` removes the field from the documents:

```dart
await Post()
    .where(PostFields.title, 'Hello')
    .update(<Change<Post>>[PostFields.categoryId.unset()]);
```

### Update or create a document

With `upsert`, `update()` makes a document from the conditions and the changes when the query finds none:

```dart
await Post()
    .where(PostFields.title, 'Hello')
    .update(<Change<Post>>[PostFields.views.set(0)], upsert: true);
```

### Update one model

`update()` on a model changes its document and the same fields of the object:

```dart
await post.update(<Change<Post>>[PostFields.views.increment()]);
```

To change the document only if it still has a value, add a condition. The result is 0 when the condition is not true:

```dart
int taken = await post
    .where(PostFields.views, 0)
    .update(<Change<Post>>[PostFields.views.set(1)]);
```

### Read a model again

`refresh()` reads all fields of the model from the database again:

```dart
await post.refresh();
```

### Find out if a model has changes

`isDirty()` gives true when `save()` has something to write. `exists` is true when the document is in the database:

```dart
if (post.isDirty()) await post.save();
```

## Delete documents

Delete one model, or all documents that a query finds. The result is the number of deleted documents:

```dart
await post.delete();
int deleted = await Post().where(PostFields.title, 'Hello').delete();
```

### Soft deletes

With `softDelete`, `delete()` keeps the document and sets `deleted_at`. Queries then ignore the document:

```dart
@MongoModel(softDelete: true)
class Note extends NoteGenerator {
  @Field()
  String? text;
}
```

```dart
await note.delete();
bool deleted = note.trashed(); // true
```

### Find soft deleted documents

`onlyTrashed()` finds only the deleted documents, and `withTrash()` finds all documents:

```dart
List<Note> deleted = await Note().onlyTrashed().get();
List<Note> all = await Note().withTrash().get();
```

### Restore a document

`restore()` brings back one model, or all deleted documents that a query finds:

```dart
await note.restore();
```

### Delete a document permanently

`forceDelete()` removes the document from the database:

```dart
await note.forceDelete();
```

## Pagination

`paginate()` gives one page and the number of all documents:

```dart
Pagination<Post> page = await Post()
    .orderByDesc(PostFields.createdAt)
    .paginate(currentPage: 1, perPage: 20);
```

The page has `total`, `perPage`, `lastPage`, `currentPage` and `data`. Its JSON has the keys `total`, `per_page`, `last_page`, `current_page` and `data`.

## Indexes

Without an index, MongoDB reads the full collection for a query. Write the indexes in the model:

```dart
@override
List<ModelIndex<Post>> get indexes => <ModelIndex<Post>>[
  ModelIndex<Post>(
    <IndexKey<Post>>[PostFields.title.asc()],
    unique: true,
  ),
  ModelIndex<Post>(<IndexKey<Post>>[
    PostFields.author.city.asc(),
    PostFields.createdAt.desc(),
  ]),
];
```

| Option | What it does |
| --- | --- |
| `unique` | No two documents can have the same values. |
| `name` | The name of the index. The default comes from the fields, like `title_1`. |
| `expireAfter` | See [Delete old documents automatically](#delete-old-documents-automatically). |
| `where` | Only the documents that the query finds are in the index, like `Post().where(PostFields.status, Status.live)`. |

### Create the indexes

`createIndexes()` makes the indexes in the database and gives their names. Call it one time for each release, before the new version starts, and not in a provider:

```dart title="bin/indexes.dart"
import 'package:dox_mongo/dox_mongo.dart';
import 'package:my_app/app/models/post.dart';
import 'package:my_app/config/mongo.dart';

Future<void> main() async {
  Mongo.open(mongoConfig);
  await Post().createIndexes();
  Mongo.close();
}
```

```bash
dart run bin/indexes.dart
```

The call keeps the indexes that are in the database already, also those that are not in the model.

### Delete old documents automatically

With `expireAfter`, MongoDB deletes each document when the date in the field is older than the duration:

```dart
ModelIndex<Visit>(
  <IndexKey<Visit>>[VisitFields.lastSeen.asc()],
  expireAfter: const Duration(days: 7),
),
```

## Calculations

The server calculates these values. Each method also works after conditions. For other calculations, see [Custom queries](#custom-queries).

### count

Count the documents:

```dart
int total = await Post().where(PostFields.status, Status.live).count();
```

### sum and avg

Get the sum or the average of a number field:

```dart
int? views = await Post().sum(PostFields.views);
double? average = await Post().avg(PostFields.views);
```

### min and max

Get the smallest or the largest value of a field:

```dart
int? least = await Post().min(PostFields.views);
DateTime? newest = await Post().max(PostFields.createdAt);
```

### groupBy

`groupBy()` gives one result for each value of a field. After it, call `count()`, `sum()`, `avg()`, `min()` or `max()`:

```dart
List<Group<String, int>> cities = await Post()
    .groupBy(PostFields.author.city)
    .count();

for (Group<String, int> city in cities) {
  print('${city.key}: ${city.value}');
}
```

The `key` is null for the documents that do not have the field.

## Custom queries

For a query that the typed methods do not have, write the query of MongoDB as JSON. `BsonDocument.fromExtendedJson()` makes the document from the text.

| In SQL | In MongoDB |
| --- | --- |
| A raw `SELECT ... WHERE` that gives models | `Post().whereRaw(filter)` |
| A raw `SELECT ... WHERE` that gives plain rows | `collection('posts').find(filter)` |
| `GROUP BY` and `JOIN` | `aggregate(stages)` |
| Any other command | `runCommand(command)` |

### whereRaw

Add a filter of MongoDB to a query. The result is a list of models:

```dart
List<Post> posts = await Post()
    .whereRaw(
      BsonDocument.fromExtendedJson(
        r'{"title": {"$regex": "^Dart"}, "views": {"$gt": 100}}',
      ),
    )
    .get();
```

### Use a value of a request

!!! warning
    Do not put text of a request into the JSON string. A user can then change the query.

For a value of a request, make the document with `setString()` and the other set methods. The value is then always data:

```dart
BsonDocument filter = BsonDocument()
  ..setDocument(
    'title',
    BsonDocument()..setString(r'$regex', RegExp.escape(search)),
  );
List<Post> posts = await Post().whereRaw(filter).get();
```

### Find on a collection

To get plain documents without a model, call `find()` on a collection of `Mongo.database()`:

```dart
List<BsonDocument> rows = await Mongo.database()
    .collection('posts')
    .find(BsonDocument.fromExtendedJson(r'{"views": {"$gt": 100}}'))
    .toList();
```

Read a value of a document with the get method of its type, like `getString()` or `getInt()`:

```dart
for (BsonDocument row in rows) {
  String title = row.getString('title');
  int views = row.getInt('views');
}
```

### aggregate

Run the stages of an aggregation on the documents that the query finds. The codec sets the type of the rows: `BsonDocumentCodec`, the codec of an `@Embedded()` class or the codec of a model:

```dart
List<BsonDocument> tags = await Post()
    .whereOp(PostFields.views, Op.gt, 0)
    .aggregate(<BsonDocument>[
      BsonDocument.fromExtendedJson(r'{"$unwind": "$tags"}'),
      BsonDocument.fromExtendedJson(
        r'{"$group": {"_id": "$tags", "posts": {"$sum": 1}}}',
      ),
    ], const BsonDocumentCodec());
```

### Aggregate on a collection

To run an aggregation without a model, get the collection from `Mongo.database()`:

```dart
List<BsonDocument> cities = await Mongo.database()
    .collection('posts')
    .aggregate(<BsonDocument>[
      BsonDocument.fromExtendedJson(r'{"$sortByCount": "$author.city"}'),
    ])
    .toList();
```

### Run a command

`runCommand()` sends any command of MongoDB and gives the answer of the server:

```dart
BsonDocument stats = await Mongo.database().runCommand(
  BsonDocument.fromExtendedJson(r'{"collStats": "posts"}'),
);
int count = stats.getInt('count');
```

## Hooks

A **hook** is a method of the model that runs before or after a write. Override it in the model:

```dart
@override
void onSaving() {
  title = title?.trim();
}
```

| Hook | Runs |
| --- | --- |
| `onSaving`, `onSaved` | before and after each `save()` |
| `onCreating`, `onCreated` | before and after `save()` adds a new document |
| `onUpdating`, `onUpdated` | before and after `save()` of a document that exists |
| `onDeleting`, `onDeleted` | before and after `delete()` of a model |

Hooks run for one model. They do not run for `insertMany()`, or for the `update()` and `delete()` of a query.

### Stop a write

Throw a `CancelModelEvent` in a hook that runs before the write. `save()` then gives false, and `delete()` gives 0:

```dart
@override
void onSaving() {
  if (title == '') throw const CancelModelEvent();
}
```

### Save with no hooks

`saveQuietly()` saves the model and runs no hooks:

```dart
await post.saveQuietly();
```

## Transactions

The writes in a **transaction** all occur together, or none of them occurs. All model queries in the function are a part of the transaction:

```dart
await Mongo.transaction(() async {
  Post current = await Post().findOrFail(post.id!);
  current.views = current.views! + 10;
  await current.save();
  await (Note()..text = 'Hello got 10 views').save();
});
```

If the function throws an error, MongoDB keeps no writes, and you get the same error. A transaction needs a replica set.

!!! warning
    Your function can run more than one time, for example when a different transaction changed the same document. Do not send an email in the function. Read each model in the function before you calculate with its values.

### Use the driver in a transaction

A command of `Mongo.database()` is a part of the transaction only when you give it `Mongo.session()`:

```dart
await Mongo.transaction(() async {
  await Mongo.database()
      .collection('logs')
      .insertOne(log, session: Mongo.session());
});
```

### Run code after the commit

The function of a transaction can run again, or the transaction can stop. `Mongo.afterCommit()` runs your code one time, and only after the commit. Use it to send an email:

```dart
await Mongo.transaction(() async {
  Note note = Note()..text = 'Hello is popular';
  await note.save();
  await Mongo.afterCommit(() => sendEmail(note));
});
```

`Mongo.transaction()` waits for your code. The queries in your code are not a part of the transaction.

For a transaction on a [second connection](#a-second-connection), add `connection: 'archive'` to `Mongo.afterCommit()` too.

## A second connection

To use a second database, open a connection with a `name`:

```dart title="lib/config/mongo.dart"
MongoConfig archiveConfig = MongoConfig(
  name: 'archive',
  url: env.mongoArchiveUrl,
);
```

```dart title="lib/providers/mongo_provider.dart"
@override
void setup() {
  Mongo.open(mongoConfig);
  Mongo.open(archiveConfig);
}
```

### Query a connection

`withConnection()` sends the query to that connection:

```dart
List<Post> archived = await Post().withConnection('archive').get();
```

### Save to a connection

The connection stays on the model, so `save()` goes to that database too:

```dart
Post post = Post()..title = 'Old';
post.withConnection('archive');
await post.save();
```

### Run a transaction on a connection

Give the name of the connection to `Mongo.transaction()`:

```dart
await Mongo.transaction(() async {
  // ...
}, connection: 'archive');
```

## Get changes as they occur

With `watch()`, the server tells your app about each insert, update and delete in the collection of a model. Thus your app does not have to ask the database again and again with a timer.

`watch()` needs a replica set. See [Supported servers](#supported-servers).

### Watch a model

`watch()` gives a stream of changes. After an insert, `fullDocument` is the new model. After an update, it is the model as it is now, or null if it is already deleted. A delete has only the `id`, and a soft delete is an update:

```dart
await for (MongoChange<Post> change in Post().watch()) {
  print('${change.operationType.name} ${change.id}');
  print(change.fullDocument?.title);
}
```

`watch()` takes no conditions, so examine each change in the loop. When the connection breaks, the stream continues automatically.

Each isolate that calls `watch()` gets all changes.

### Stop the stream

To stop, cancel the subscription of the stream. With `await for`, a `break` in the loop does the same:

```dart
import 'dart:async';

StreamSubscription<MongoChange<Post>> changes = Post().watch().listen((
  MongoChange<Post> change,
) {
  print(change.id);
});

await changes.cancel();
```

### Continue after a restart

The app gets no changes while it is stopped. To get them after the start, keep the `resumeToken` of the stream after each change:

```dart
MongoChangeStream<Post> stream = Post().watch();

await for (MongoChange<Post> change in stream) {
  // ...
  await Cache().forever(
    'post_changes',
    stream.resumeToken!.toExtendedJson(),
  );
}
```

Do this in only one isolate, because all isolates would write the same key.

Then give the token to `startAfter`. The stream continues after the last change that the app got:

```dart
String? token = await Cache().get('post_changes');

MongoChangeStream<Post> stream = Post().watch(
  startAfter: token == null ? null : BsonDocument.fromExtendedJson(token),
);
```

## Controllers

### Return a model

Return a model, a list of models or a page from a controller. Dox sends it as JSON, without the hidden fields:

```dart
Future<Pagination<Post>> index(DoxRequest req) => Post()
    .orderByDesc(PostFields.createdAt)
    .paginate(
      currentPage: int.tryParse('${req.input('page')}') ?? 1,
      perPage: 20,
    );
```

Each model has this JSON:

```json
{
  "id": "6b37665124c7c23e533573c7",
  "title": "Hello",
  "views": 101,
  "status": "live",
  "category_id": null,
  "author": { "name": "Aye", "city": "Yangon" },
  "tags": ["dart"],
  "created_at": "2027-01-01T08:39:45.161Z",
  "updated_at": "2027-01-01T08:39:45.161Z"
}
```

### Read the input with a DTO

Use a [`@Dto()` class](../the-basic/dto.md) for the input, and make the model from it. A DTO can be in the same file as the model:

```dart
@Dto()
class CreatePostDto {
  CreatePostDto({required this.title, this.author});

  @MinLength(3)
  final String title;
  final String? author;
}
```

```dart
Future<Post> store(DoxRequest req, CreatePostDto dto) async {
  String? author = dto.author;
  Post post = Post()
    ..title = dto.title
    ..author = author == null ? null : Author(name: author);
  await post.save();
  return post;
}
```

### Bind a route parameter to a model

With [route model binding](../the-basic/routing.md#route-model-binding), the controller gets the model. If there is no such document, Dox sends a 404:

```dart
class ApiRouter extends Router {
  @override
  void register() {
    Route.bind<Post>('post', _post);
    Route.get<PostController>(
      '/posts/{post}',
      (PostController c) => c.show,
    );
  }

  static Future<Post?> _post(String id) => Post().findByHex(id);
}
```

```dart
Post show(DoxRequest req, Post post) => post;
```

### Return the rows of getAs

To return the rows of `getAs()`, use `jsonList()` of the codec. For one row, use `json()`:

```dart
Future<List<JsonWritable>> titles(DoxRequest req) async {
  const PostTitleCodec codec = PostTitleCodec();
  return codec.jsonList(await Post().getAs(codec));
}
```

## Store queue jobs in MongoDB

`dox_mongo_queue` keeps the jobs of the [queue](../digging-deeper/queue.md) in your MongoDB database, so the queue needs no second database. A job that you dispatch in a transaction is a part of the transaction.

### Install the queue driver

Add the package and `dox_queue`:

```bash
dart pub add dox_mongo_queue dox_queue
```

### Set the queue driver

Set `mongo` as the driver in the queue config:

```dart title="lib/config/queue.dart"
import 'package:dox_queue/dox_queue.dart';

import '../generated/jobs.g.dart';

QueueConfig queueConfig = QueueConfig(
  driver: 'mongo',
  jobs: jobRegistry,
);
```

### Add the queue provider

Extend `MongoQueueProvider`, then run `dart run build_runner build`:

```dart title="lib/providers/queue_provider.dart"
import 'package:dox_mongo_queue/dox_mongo_queue.dart';

import '../config/queue.dart';

class AppQueueProvider extends MongoQueueProvider {
  AppQueueProvider() : super(queueConfig);
}
```

The queue makes its collections `jobs`, `failed_jobs` and `job_batches` when it uses them for the first time.

### Run the worker

Add [the worker file](../digging-deeper/queue.md#the-worker-file) of the queue page, then start a worker:

```bash
dox queue:work
```

Jobs, delays, retries, chains, batches and the worker commands are the same for all drivers. See [Queue](../digging-deeper/queue.md).

### Dispatch a job in a transaction

A job that you dispatch in `Mongo.transaction()` is a part of the transaction. The workers get the job only after the commit. If the transaction stops, the job is not in the queue:

```dart
await Mongo.transaction(() async {
  Post post = Post()..title = 'Hello';
  await post.save();
  await SendPostEmail(postId: '${post.id}').dispatch();
});
```

### Dispatch a unique job in a transaction

The lock of a [unique job](../digging-deeper/queue.md#unique-jobs) is in the cache, and the cache is not a part of the transaction. Thus `dispatch()` of a unique job throws a `StateError` in a transaction. Dispatch the job [after the commit](#run-code-after-the-commit):

```dart
await Mongo.transaction(() async {
  await post.save();
  await Mongo.afterCommit(
    () => UpdateSearchIndex(postId: '${post.id}').dispatch(),
  );
});
```

## Store the cache in MongoDB

`dox_mongo_cache` keeps the [cache](../digging-deeper/cache.md) in a collection of your MongoDB database. All servers then share the cache items and the locks, and you need no Redis.

### Install the cache driver

Add the package:

```bash
dart pub add dox_mongo_cache
```

### Register the cache driver

Register the driver in the provider, after `Mongo.open()`:

```dart title="lib/providers/mongo_provider.dart"
import 'package:dox_core/dox_core.dart';
import 'package:dox_mongo/dox_mongo.dart';
import 'package:dox_mongo_cache/dox_mongo_cache.dart';
import 'package:my_app/config/mongo.dart';

class MongoProvider extends DoxProvider {
  @override
  void setup() {
    Mongo.open(mongoConfig);
    Dox().cache.extend(
      'mongo',
      MongoCacheDriverFactory(Dox().cache.config.encrypter),
    );
  }

  @override
  void shutdown() => Mongo.close();
}
```

### Add the cache store

Add a store with the `mongo` driver to the cache config:

```dart title="lib/config/cache.dart"
import 'package:dox_core/dox_core.dart';

CacheConfig cache = CacheConfig(
  defaultStore: 'mongo',
  stores: <String, Map<String, dynamic>>{
    'mongo': <String, dynamic>{'driver': 'mongo'},
  },
);
```

| Option | Default | What it does |
| --- | --- | --- |
| `collection` | `cache` | The name of the collection. |
| `connection` | default | The name of the connection. See [A second connection](#a-second-connection). |
| `prefix` | `dox_cache:` | The start of each key. |
| `encrypt` | false | Encrypt the values with the key of the app. Integers stay readable. |

The store makes its collection, and MongoDB deletes the expired items. `Cache()` works in the same way as with all other stores. See [Cache](../digging-deeper/cache.md).

## Without Dox

`dox_mongo` also works in a Dart program that does not use Dox. Add the packages and write the models in the same way:

```bash
dart pub add dox_mongo dev:dox_mongo_builder dev:build_runner
```

Open the connection before the first query, and close it at the end. `toJson()` gives an object for `jsonEncode()`:

```dart
import 'dart:convert';

import 'package:dox_mongo/dox_mongo.dart';

Future<void> main() async {
  Mongo.open(
    const MongoConfig(url: 'mongodb://localhost:27017/blog'),
  );

  Note note = Note()..text = 'Hello';
  await note.save();
  print(jsonEncode(note.toJson()));

  Mongo.close();
}
```

## The driver

`dox_mongo` uses `dox_mongo_driver`, a MongoDB driver in Dart. For a command that the models do not have, `Mongo.database()` gives the database of the driver, and `Mongo.client()` gives the client:

```dart
MongoCollection<BsonDocument> logs = Mongo.database().collection('logs');
await logs.insertOne(BsonDocument()..setString('text', 'Hello'));
```

You can also use the driver without the models. See the [README of the driver](https://github.com/dartondox/dox-mongo/tree/main/packages/dox-mongo-driver#readme):

```dart
MongoClient client = MongoClient.open('mongodb://localhost:27017/blog');
MongoCollection<BsonDocument> posts = client
    .database('blog')
    .collection('posts');
await posts.insertOne(BsonDocument()..setString('title', 'Hello'));
client.close();
```

## Supported servers

| Server | Supported |
| --- | --- |
| MongoDB 7.0 or newer | yes |
| One server | yes, but without transactions and `watch()` |
| Replica set | yes |
| MongoDB Atlas, with a `mongodb+srv://` connection string | yes |
| Sharded cluster | no |

For a replica set, write the members and the name of the set in the connection string:

```py title=".env"
MONGO_URL=mongodb://db1:27017,db2:27017,db3:27017/blog?replicaSet=rs0
```

To use TLS, add `tls=true` to the connection string.

## Next steps

- [DTO](../the-basic/dto.md): check the input before you make a model from it.
- [Route model binding](../the-basic/routing.md#route-model-binding): get the model in the controller.
- [Providers](../digging-deeper/providers.md): how Dox opens the connection in each isolate.
- [Environment Variables](../digging-deeper/env.md): keep the connection string out of the code.
- [ORM](../database/index.md): models for Postgres, MySQL and SQLite.
