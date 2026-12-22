---
icon: lucide/ruler
---

# Vector search

Vector search finds the rows that are most similar to a text or an image, for example to show related articles or to search by meaning.

An **embedding** is a list of numbers that an AI model makes from a text. Two texts with a similar meaning get similar numbers. You save the embedding of each row in a vector column, and then you sort the rows by their distance to the embedding of a search text.

Vector search works on Postgres with the pgvector extension. MySQL, MariaDB and SQLite throw an `UnsupportedError`.

## Setup

The Postgres server must have pgvector. The `postgres` Docker image does not have it, so use the `pgvector/pgvector` image:

```bash
docker run -d --name my_app_db -p 5432:5432 \
  -e POSTGRES_PASSWORD=password pgvector/pgvector:pg16
```

### The migration

`ensureVectorExtension()` turns on pgvector in the database. `vector()` adds the column, and `vectorIndex()` adds an index that keeps the search fast:

```dart title="db/migration/2026_10_21_120000_create_docs_table.dart"
import 'package:dox_migration/dox_migration.dart';

class CreateDocsTable extends Migration {
  @override
  Future<void> up(Schema schema) async {
    await schema.ensureVectorExtension();
    await schema.create('docs', (Table table) {
      table.id();
      table.string('title');
      table.vector('embedding', 1536).nullable();
      table.vectorIndex('embedding');
      table.timestamps();
    });
  }

  @override
  Future<void> down(Schema schema) async {
    await schema.dropIfExists('docs');
  }
}
```

The number is the number of items in one embedding. It must be the same as the output of your embedding model. An index can have a maximum of 2000 dimensions.

### The model

Add `VectorCast()` to the column, and the model reads and saves it as a `List<double>`:

```dart title="lib/app/models/doc/doc.model.dart"
import 'package:dox_orm/dox_orm.dart';

part 'doc.model.g.dart';

@DoxModel(table: 'docs')
class Doc extends DocGenerator {
  @Column()
  String? title;

  @Column(cast: VectorCast())
  List<double>? embedding;

  @override
  List<String> get hidden => <String>['embedding'];
}
```

`hidden` keeps the long list out of the JSON of the model.

## Saving an embedding

The ORM does not make embeddings. Your app gets them from an embedding API. Write a function that sends a text to the API and returns a `List<double>` with as many items as the column has:

```dart
Future<List<double>> embed(String text) async {
  // call your embedding API here
}
```

Then save the list like any other value:

```dart
Doc doc = Doc()
  ..title = 'How to bake bread'
  ..embedding = await embed('How to bake bread');
await doc.save();
```

A list with the wrong number of items makes the save fail.

## Finding similar rows

`orderByVectorDistance()` puts the most similar rows first. Always add `limit()`, because Postgres uses the index only with a limit:

```dart
List<double> query = await embed('bread recipe');

List<Doc> docs = await Doc()
    .orderByVectorDistance('embedding', query)
    .limit(5)
    .get();
```

An index is approximate. With a large limit, or with `where` conditions, it can return fewer rows than match. If this occurs, increase `hnsw.ef_search` or turn on `hnsw.iterative_scan` in Postgres.

`chunk()` and `lazy()` throw a `StateError` on a query with `orderByVectorDistance()`.

### Keeping only close matches

`whereVectorDistance()` keeps only the rows with a distance of at most `max`:

```dart
List<Doc> docs = await Doc()
    .whereVectorDistance('embedding', query, max: 0.4)
    .orderByVectorDistance('embedding', query)
    .limit(5)
    .get();
```

### Getting the distance

`selectVectorDistance()` adds the distance to each row. Read it from `originalMap`:

```dart
List<Doc> docs = await Doc()
    .selectVectorDistance('embedding', query)
    .orderByVectorDistance('embedding', query)
    .limit(5)
    .get();

double distance = docs.first.originalMap['distance'];
```

`as` gives the value another name:

```dart
Doc().selectVectorDistance('embedding', query, as: 'score');
```

Call `select()` before `selectVectorDistance()`, because `select()` replaces the columns.

## A search route

This controller takes a search text and returns the 5 most similar rows with their distance:

```dart title="lib/app/http/controllers/search.controller.dart"
import 'package:dox_core/dox_core.dart';

@Inject()
class SearchController {
  Future<List<Map<String, dynamic>>> index(DoxRequest req) async {
    List<double> query = await embed(req.input('q', ''));

    List<Doc> docs = await Doc()
        .selectVectorDistance('embedding', query)
        .whereVectorDistance('embedding', query, max: 0.6)
        .orderByVectorDistance('embedding', query)
        .limit(5)
        .get();

    return <Map<String, dynamic>>[
      for (Doc doc in docs)
        <String, dynamic>{
          'id': doc.id,
          'title': doc.title,
          'distance': doc.originalMap['distance'],
        },
    ];
  }
}
```

```dart title="lib/routes/api.dart"
Route.get('/search', (SearchController c) => c.index);
```

## Choosing a distance

The distance is how pgvector compares two vectors. A smaller distance is always a better match:

| Distance | What it measures | Use it for |
|---|---|---|
| `VectorDistance.cosine` | The angle between the vectors, from 0 to 2. The default. | Text embeddings. |
| `VectorDistance.l2` | The straight line between the vectors. | Embeddings where the length has a meaning. |
| `VectorDistance.innerProduct` | The negative inner product. | Vectors of length 1, where it is the fastest. |

The index and each query must use the same distance, or Postgres does not use the index:

```dart
table.vectorIndex('embedding', distance: VectorDistance.l2);

Doc().orderByVectorDistance('embedding', query,
    distance: VectorDistance.l2);
```

`whereVectorDistance()` and `selectVectorDistance()` take `distance` too. A second index on the same column needs its own `name`.

## Next steps

- [Schema](schema.md): the other column types and indexes.
- [Attribute casts](model/casts.md): the other casts of a model.
- [Query builder](query-builder.md): the other methods of a query.
